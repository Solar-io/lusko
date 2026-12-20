// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §3.2 `ai_proposals`, §8.5). What the AI path reads from and writes to the store: the clips a
// run may look at, the proposals it leaves, the daily count and the failure count. TEST-LINKED. No network code and no pasteboard, like the store.
//
// A proposal row's `status` is one of
//   pending    a suggestion waiting for the person ("Ready to review")
//   filed      filed automatically (`autoFile` on); the membership is `added_by = 'ai'`, `confirmed = 0`, which protects nothing (§6.1, S3)
//   accepted   the person accepted it, or confirmed an automatic filing
//   dismissed  the person said no
//   none       the model had no suggestion for the item, kept so it is not asked about again
//   excluded   the item was kept out of a request; `reason` holds the code of the rule, never content
// The rows go with their item (`deleteRows` removes them), so a proposal can never outlive what it is about.

import Foundation
import SQLite3

/// A clip as the AI path sees it: no rich payload, no path, no image.
struct LuskoClipAIRow: Equatable, Sendable {
    var id: String
    var column: String
    var body: String?
    var cleanURL: String?
    var sourceBundleID: String?
    var aiNever: Bool
    var inExcludedCollection: Bool
    var preview: String
    /// A copied picture: `imageName` is its file in the store's images folder.
    var imageName: String? = nil
    var imageWidth: Int? = nil
    var imageHeight: Int? = nil

    var isPicture: Bool { imageName != nil }

    var candidate: LuskoClipPrivacy.Candidate {
        LuskoClipPrivacy.Candidate(id: id, column: column, kindIsText: !isPicture, isPicture: isPicture, body: body, cleanURL: cleanURL, sourceBundleID: sourceBundleID,
                                   aiNever: aiNever, inExcludedCollection: inExcludedCollection)
    }
}

enum LuskoClipProposalStatus: String, Equatable, Sendable { case pending, filed, accepted, dismissed, none, excluded }

struct LuskoClipProposal: Equatable, Sendable {
    var id: String
    var itemID: String
    var collectionID: String?
    var newName: String?
    var confidence: Double
    var reason: String?
    var model: String
    var createdAt: Date
    var status: LuskoClipProposalStatus
}

extension LuskoClipStore {
    // MARK: What a run may look at

    /// Text-kind History rows that no proposal has been made about and that sit in no collection, newest first, or exactly `ids` when the person
    /// selected them. Eligibility is NOT decided here: `LuskoClipPrivacy` decides, at send time.
    /// `pictures`: also the copied pictures (only a run whose provider can look at one asks for them; otherwise a picture is never selected, as before).
    func aiRows(ids: [String]? = nil, limit: Int = 200, pictures: Bool = false) throws -> [LuskoClipAIRow] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipAIRow] = []
        var clauses = [pictures ? "(i.kind = 'text' OR (i.kind = 'image' AND i.image_name IS NOT NULL))" : "i.kind = 'text'"]
        var binds: [FilerBind] = []
        if let ids {
            guard !ids.isEmpty else { return [] }
            clauses.append("i.id IN (\(Self.marks(ids.count)))")
            binds += ids.map { .text($0) }
        } else {
            clauses += ["i.in_history = 1",
                        "NOT EXISTS (SELECT 1 FROM collection_items m WHERE m.item_id = i.id AND m.deleted_at IS NULL)",
                        "NOT EXISTS (SELECT 1 FROM ai_proposals p WHERE p.item_id = i.id AND p.status <> 'excluded')"]
        }
        try query("""
            SELECT i.id, COALESCE(i.column_user, i.column_auto), i.body, i.clean_url, i.source_bundle_id, i.ai_never, i.preview, i.image_name, i.image_width, i.image_height,
              EXISTS(SELECT 1 FROM collection_items m JOIN collections c ON c.id = m.collection_id
                     WHERE m.item_id = i.id AND m.deleted_at IS NULL AND c.deleted_at IS NULL AND c.ai_excluded = 1)
            FROM items i WHERE \(clauses.joined(separator: " AND ")) ORDER BY i.last_copied_at DESC, i.id LIMIT ?
            """, binds + [.int(Int64(limit))], deadline: nil) { s in
            out.append(LuskoClipAIRow(id: Self.text(s, 0) ?? "", column: Self.text(s, 1) ?? "", body: Self.text(s, 2), cleanURL: Self.text(s, 3),
                                      sourceBundleID: Self.text(s, 4), aiNever: sqlite3_column_int64(s, 5) != 0,
                                      inExcludedCollection: sqlite3_column_int64(s, 10) != 0, preview: Self.text(s, 6) ?? "",
                                      imageName: Self.text(s, 7), imageWidth: sqlite3_column_type(s, 8) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 8)),
                                      imageHeight: sqlite3_column_type(s, 9) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 9))))
            return true
        }
        return out
    }

    /// "Never send this item to an AI" (§8.3 rule 4).
    /// The one flag, without the row: what a menu needs to show its check mark, and no more.
    func aiNever(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ((try? scalar("SELECT ai_never FROM items WHERE id = ?", [.text(id)])) ?? 0) != 0
    }

    func setAINever(_ id: String, _ never: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET ai_never = ? WHERE id = ?", [.int(never ? 1 : 0), .text(id)])
    }

    /// "Keep this collection's neighbourhood out of any request" (§8.3 rule 4): its items are never sent, and it is never offered as a place.
    func setCollectionAIExcluded(_ id: String, _ excluded: Bool, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE collections SET ai_excluded = ?, updated_at = ? WHERE id = ?", [.int(excluded ? 1 : 0), .real(now.timeIntervalSince1970), .text(id)])
    }

    func setCollectionAIHint(_ id: String, _ hint: String?, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE collections SET ai_hint = ?, updated_at = ? WHERE id = ?", [hint.map { .text($0) } ?? .null, .real(now.timeIntervalSince1970), .text(id)])
    }

    // MARK: Proposals

    @discardableResult
    func recordProposal(itemID: String, collectionID: String?, newName: String?, confidence: Double, reason: String?, model: String,
                        status: LuskoClipProposalStatus, now: Date = Date()) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        guard try scalar("SELECT count(*) FROM items WHERE id = ?", [.text(itemID)]) == 1 else { return nil }
        return try transaction {
            // One live answer per item: an exclusion noted earlier, or an older answer, is replaced.
            try run("DELETE FROM ai_proposals WHERE item_id = ? AND status IN ('excluded', 'none', 'pending')", [.text(itemID)])
            let id = UUID().uuidString
            try run("INSERT INTO ai_proposals(id, item_id, collection_id, new_name, confidence, reason, model, created_at, status) VALUES(?,?,?,?,?,?,?,?,?)",
                    [.text(id), .text(itemID), collectionID.map { .text($0) } ?? .null, newName.map { .text($0) } ?? .null, .real(confidence),
                     reason.map { .text($0) } ?? .null, .text(model), .real(now.timeIntervalSince1970), .text(status.rawValue)])
            return id
        }
    }

    func proposals(status: LuskoClipProposalStatus) throws -> [LuskoClipProposal] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipProposal] = []
        try query("""
            SELECT id, item_id, collection_id, new_name, confidence, reason, model, created_at, status FROM ai_proposals WHERE status = ?
            ORDER BY created_at DESC, id
            """, [.text(status.rawValue)], deadline: nil) { s in
            out.append(LuskoClipProposal(id: Self.text(s, 0) ?? "", itemID: Self.text(s, 1) ?? "", collectionID: Self.text(s, 2), newName: Self.text(s, 3),
                                         confidence: sqlite3_column_double(s, 4), reason: Self.text(s, 5), model: Self.text(s, 6) ?? "",
                                         createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 7)),
                                         status: LuskoClipProposalStatus(rawValue: Self.text(s, 8) ?? "") ?? .none))
            return true
        }
        return out
    }

    func proposal(id: String) -> LuskoClipProposal? {
        lock.lock(); defer { lock.unlock() }
        var found: LuskoClipProposal?
        try? query("SELECT id, item_id, collection_id, new_name, confidence, reason, model, created_at, status FROM ai_proposals WHERE id = ?", [.text(id)], deadline: nil) { s in
            found = LuskoClipProposal(id: Self.text(s, 0) ?? "", itemID: Self.text(s, 1) ?? "", collectionID: Self.text(s, 2), newName: Self.text(s, 3),
                                      confidence: sqlite3_column_double(s, 4), reason: Self.text(s, 5), model: Self.text(s, 6) ?? "",
                                      createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 7)),
                                      status: LuskoClipProposalStatus(rawValue: Self.text(s, 8) ?? "") ?? .none)
            return false
        }
        return found
    }

    func setProposalStatus(_ id: String, _ status: LuskoClipProposalStatus) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE ai_proposals SET status = ? WHERE id = ?", [.text(status.rawValue), .text(id)])
    }

    func proposalCount(status: LuskoClipProposalStatus) -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("SELECT count(*) FROM ai_proposals WHERE status = ?", [.text(status.rawValue)])) ?? 0)
    }

    // MARK: Daily count and failures (the `meta` table)

    /// How many items were sent today. `day` is a plain `yyyy-MM-dd` string chosen by the caller, so a test can say what day it is.
    func aiItemsSent(day: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let value = (try? text("SELECT value FROM meta WHERE key = 'ai_day'")) ?? nil, let separator = value.firstIndex(of: "|"),
              value[..<separator] == day[...] else { return 0 }
        return Int(value[value.index(after: separator)...]) ?? 0
    }

    func addAIItemsSent(_ count: Int, day: String) throws {
        lock.lock(); defer { lock.unlock() }
        let total = aiItemsSent(day: day) + count
        try run("INSERT OR REPLACE INTO meta(key, value) VALUES('ai_day', ?)", [.text("\(day)|\(total)")])
    }

    func aiConsecutiveFailures() -> Int {
        lock.lock(); defer { lock.unlock() }
        let stored = (try? text("SELECT value FROM meta WHERE key = 'ai_failures'")) ?? nil
        return stored.flatMap { Int($0) } ?? 0
    }

    func setAIConsecutiveFailures(_ count: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT OR REPLACE INTO meta(key, value) VALUES('ai_failures', ?)", [.text(String(count))])
    }

    // MARK: Automatic filings

    /// Every live membership an AI made that the person has not confirmed: the list that can be undone (§8.5).
    func automaticFilings() throws -> [LuskoClipMembership] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipMembership] = []
        try query("""
            SELECT m.id, m.collection_id, m.item_id, m.title, m.sort_key, m.added_by, m.confirmed FROM collection_items m
            JOIN collections c ON c.id = m.collection_id AND c.deleted_at IS NULL
            WHERE m.deleted_at IS NULL AND m.added_by = 'ai' AND m.confirmed = 0 ORDER BY m.created_at DESC, m.id
            """, [], deadline: nil) {
            out.append(LuskoClipMembership(id: Self.text($0, 0) ?? "", collectionID: Self.text($0, 1) ?? "", itemID: Self.text($0, 2) ?? "", title: Self.text($0, 3),
                                           sortKey: sqlite3_column_double($0, 4), addedBy: Self.text($0, 5) ?? "", confirmed: sqlite3_column_int64($0, 6) != 0))
            return true
        }
        return out
    }
}
