// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.5). What the person does with what the AI left: "Ready to review" (accept or dismiss, one at
// a time or in bulk) and the list of automatic filings (undo singly or in bulk, or accept to make one permanent). No AppKit, no network, TEST-LINKED;
// the styled page that draws it is Q6's. Every method touches the store, so the host calls them on the store queue; the published state is for views.
//
// ACCEPTING IS THE ONLY WAY A PROPOSAL BECOMES A FILING THAT PROTECTS ITEMS. An accepted proposal is `confirmed = 1` (and stays `added_by = 'ai'`, so
// the provenance is kept); an automatic filing is `confirmed = 0` until the person confirms it, and retention treats it as unprotected (S3).
// A new collection exists only because the person accepted a proposal that suggested its name.

import Combine
import Foundation

final class LuskoClipAIReviewModel: ObservableObject {
    struct Entry: Equatable, Sendable {
        var proposalID: String
        var itemID: String
        var preview: String
        /// The existing collection the item was (or would be) filed in.
        var collectionName: String?
        /// A suggested NEW collection, shown as a suggestion only.
        var newName: String?
        var confidence: Double
        var reason: String
    }

    @Published private(set) var ready: [Entry] = []
    @Published private(set) var filed: [Entry] = []

    private let store: LuskoClipStore
    private let now: () -> Date

    init(store: LuskoClipStore, now: @escaping () -> Date = { Date() }) {
        self.store = store
        self.now = now
        reload()
    }

    func reload() {
        let names = Dictionary(uniqueKeysWithValues: ((try? store.collections()) ?? []).map { ($0.id, $0.name) })
        func entries(_ status: LuskoClipProposalStatus) -> [Entry] {
            ((try? store.proposals(status: status)) ?? []).compactMap { proposal in
                // A suggestion for a collection that has since been deleted has nowhere to go.
                if let id = proposal.collectionID, names[id] == nil { return nil }
                guard let item = store.item(id: proposal.itemID) else { return nil }
                return Entry(proposalID: proposal.id, itemID: proposal.itemID, preview: item.row.preview, collectionName: proposal.collectionID.flatMap { names[$0] },
                             newName: proposal.newName, confidence: proposal.confidence, reason: proposal.reason ?? "")
            }
        }
        ready = entries(.pending)
        filed = entries(.filed)
    }

    // MARK: Ready to review

    /// Files the item where the proposal says. A suggested new name creates the collection now, because the person just said yes (an existing
    /// collection of that name is reused). Returns false when there was nowhere to file it.
    @discardableResult
    func accept(_ proposalID: String) -> Bool {
        defer { reload() }
        guard let proposal = store.proposal(id: proposalID), proposal.status == .pending else { return false }
        guard let target = collectionID(for: proposal, creating: true),
              (try? store.addToCollection(itemID: proposal.itemID, collectionID: target, addedBy: "ai", confirmed: true, now: now())) != nil else { return false }
        try? store.setProposalStatus(proposalID, .accepted)
        return true
    }

    func dismiss(_ proposalID: String) {
        defer { reload() }
        guard let proposal = store.proposal(id: proposalID), proposal.status == .pending else { return }
        try? store.setProposalStatus(proposalID, .dismissed)
    }

    @discardableResult
    func acceptAll(_ proposalIDs: [String]? = nil) -> Int {
        let ids = proposalIDs ?? ready.map(\.proposalID)
        let accepted = ids.filter { accept($0) }.count
        reload()
        return accepted
    }

    func dismissAll(_ proposalIDs: [String]? = nil) {
        for id in proposalIDs ?? ready.map(\.proposalID) { dismiss(id) }
        reload()
    }

    // MARK: Automatic filings

    /// Makes an automatic filing the person's own: it now protects the item from retention.
    func confirm(_ proposalID: String) {
        defer { reload() }
        guard let proposal = store.proposal(id: proposalID), proposal.status == .filed, let collection = proposal.collectionID else { return }
        try? store.confirmMembership(itemID: proposal.itemID, collectionID: collection, now: now())
        try? store.setProposalStatus(proposalID, .accepted)
    }

    func confirmAll() {
        for entry in filed { confirm(entry.proposalID) }
        reload()
    }

    /// Takes the item out of the collection the AI put it in. The item stays in History, and is not offered to the AI again.
    func undo(_ proposalID: String) {
        defer { reload() }
        guard let proposal = store.proposal(id: proposalID), proposal.status == .filed, let collection = proposal.collectionID else { return }
        // Only the AI's own unconfirmed filing is undone; a membership the person has confirmed since is theirs.
        let stillAutomatic = ((try? store.automaticFilings()) ?? []).contains { $0.itemID == proposal.itemID && $0.collectionID == collection }
        if stillAutomatic { _ = try? store.removeFromCollection(itemID: proposal.itemID, collectionID: collection, now: now()) }
        try? store.setProposalStatus(proposalID, .dismissed)
    }

    func undoAll() {
        for entry in filed { undo(entry.proposalID) }
        reload()
    }

    // MARK: Helpers

    private func collectionID(for proposal: LuskoClipProposal, creating: Bool) -> String? {
        let existing = (try? store.collections()) ?? []
        if let id = proposal.collectionID { return existing.contains { $0.id == id } ? id : nil }
        guard creating, let name = proposal.newName, !name.isEmpty else { return nil }
        if let same = existing.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return same.id }
        return try? store.createCollection(name: name, now: now())
    }
}
