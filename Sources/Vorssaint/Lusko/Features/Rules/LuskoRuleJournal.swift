// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M5. The journal: one record per run, appended, never rewritten, and the rules
// for reversing a run. PURE up to the injected directory and probe.
//
// The shape is deliberately the same as Messaging downloads' UndoTransaction (actions with a
// current path and a restore path, refuse to undo when the file is no longer where the run left
// it); the idea is copied here with this note rather than editing upstream to make it public
// (WPA-ADAPTER: every upstream edit is permanent rebase cost).
//
// UNDO NEVER GUESSES. Each operation is reversed only if the thing at the recorded path is
// still the same file (volume + inode) the run put there, and never onto an occupied path.
// Anything else is skipped and reported.

import Foundation

struct LuskoRuleJournalOp: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case move, copy, trash, archive, setTags, setLabel, open, reveal, notify
    }

    var kind: Kind
    /// Where the item was before the operation (for tags/label: the path it was at).
    var from: String?
    /// Where the item is after it: new path, created copy/zip, or the resulting Trash path.
    var to: String?
    /// Volume + inode of the item at `to` right after the operation.
    var fileKey: String?
    var beforeTags: [String]?
    var afterTags: [String]?
    var beforeLabel: Int?
    var afterLabel: Int?

    var isUndoable: Bool {
        switch kind {
        case .open, .reveal, .notify: return false
        default: return true
        }
    }
}

struct LuskoRuleTransaction: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var setID: String
    var ruleID: String
    var ruleName: String
    var at: Date
    /// The file's path when the rule started.
    var path: String
    var fileKey: String
    /// What actually happened, in order. A run that failed midway holds the part that succeeded.
    var ops: [LuskoRuleJournalOp]
    /// Set when an operation failed; the remaining operations did not run.
    var error: String?
    /// LUSKO: Organizer. The AI batch this run belonged to, so a whole batch can be undone together.
    /// Optional: a missing value decodes as nil, so existing Rules journals still read. Rules never sets it.
    var batchID: String?
    /// What Smart Suggestions may learn from this run (a vendor, a document type, a source host), short single-line
    /// text. Optional: a missing value decodes as nil, so existing journals still read. Rules never sets it.
    var hints: [String: String]?
    /// LUSKO: Organizer. Folders this run made on the way (a dated folder that did not exist), shallowest first, so Undo can
    /// remove the ones that are empty again. Optional: a missing value decodes as nil, so existing journals still read.
    var createdFolders: [String]?
}

protocol LuskoRuleUndoProbe {
    func exists(_ path: String) -> Bool
    /// Volume + inode, nil when nothing is at the path.
    func fileKey(_ path: String) -> String?
    func tags(_ path: String) -> [String]?
    func label(_ path: String) -> Int?
}

enum LuskoRuleUndoStep: Equatable, Sendable {
    /// Put the item back. Never onto an existing path.
    case move(from: String, to: String)
    /// Send an item that the run created to the Trash.
    case trash(path: String)
    case setTags(path: String, tags: [String])
    case setLabel(path: String, label: Int)
}

enum LuskoRuleUndoDecision: Equatable, Sendable {
    case perform(LuskoRuleUndoStep)
    case skip(String)
    case notUndoable
}

enum LuskoRuleUndo {
    /// Decides how to reverse one journaled operation, right now, against the real state.
    static func decide(_ op: LuskoRuleJournalOp, probe: LuskoRuleUndoProbe) -> LuskoRuleUndoDecision {
        func name(_ p: String?) -> String { ((p ?? "?") as NSString).lastPathComponent }

        /// The item at `path` must be the file the run left there.
        func sameFile(_ path: String) -> String? {
            guard let recorded = op.fileKey, !recorded.isEmpty else { return "cannot verify \(name(path)): the run did not record its identity" }
            guard let actual = probe.fileKey(path) else { return "\(name(path)) is no longer at \(path)" }
            if actual != recorded { return "the file at \(path) is not the one this run moved (it was replaced or changed)" }
            return nil
        }

        switch op.kind {
        case .open, .reveal, .notify:
            return .notUndoable

        case .move, .trash:
            guard let from = op.from, let to = op.to else { return .skip("incomplete journal entry") }
            if let problem = sameFile(to) { return .skip(problem) }
            // (On a case-insensitive volume a case-only rename leaves `from` "existing": that is the same file.)
            if probe.exists(from), probe.fileKey(from) != op.fileKey { return .skip("\(name(from)) cannot be put back: something is already at \(from)") }
            return .perform(.move(from: to, to: from))

        case .copy, .archive:
            guard let to = op.to else { return .skip("incomplete journal entry") }
            if let problem = sameFile(to) { return .skip(problem) }
            return .perform(.trash(path: to))

        case .setTags:
            guard let path = op.to ?? op.from, let before = op.beforeTags, let after = op.afterTags else { return .skip("incomplete journal entry") }
            if let problem = sameFile(path) { return .skip(problem) }
            guard let current = probe.tags(path), Set(current) == Set(after) else {
                return .skip("the tags on \(name(path)) changed since the run; left alone")
            }
            return .perform(.setTags(path: path, tags: before))

        case .setLabel:
            guard let path = op.to ?? op.from, let before = op.beforeLabel, let after = op.afterLabel else { return .skip("incomplete journal entry") }
            if let problem = sameFile(path) { return .skip(problem) }
            guard probe.label(path) == after else { return .skip("the color label on \(name(path)) changed since the run; left alone") }
            return .perform(.setLabel(path: path, label: before))
        }
    }
}
