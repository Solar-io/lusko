// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The undo decision Filer's Undo is built on (`LuskoRuleUndo.decide`): a file goes back only if it is still where the run left it, by identity, and never onto an
// occupied name. The ledger and the JSONL journal that sat beside it went with the rules engine (docs/lusko/WPN-FILER-REBUILD.md Slice 12).

import Foundation

final class LuskoRulesFakeUndoProbe: LuskoRuleUndoProbe {
    var keys: [String: String]            // path -> file key
    var tagsAt: [String: [String]] = [:]
    var labelsAt: [String: Int] = [:]
    init(keys: [String: String] = [:]) { self.keys = keys }
    func exists(_ path: String) -> Bool { keys[path] != nil }
    func fileKey(_ path: String) -> String? { keys[path] }
    func tags(_ path: String) -> [String]? { tagsAt[path] }
    func label(_ path: String) -> Int? { labelsAt[path] }
}

enum LuskoRulesUndoTests {
    static func run(_ suite: TestSuite) {
        suite.run("RulesUndo.undo_refusesMovedFile") { refusesMoved(suite) }
        suite.run("RulesUndo.moveTrashCopyArchive") { kinds(suite) }
        suite.run("RulesUndo.tagsAndLabelOnlyIfUnchanged") { tagsLabel(suite) }
    }

    private static func refusesMoved(_ suite: TestSuite) {
        let n = "RulesUndo.undo_refusesMovedFile"
        let op = LuskoRuleJournalOp(kind: .move, from: "/a/x.pdf", to: "/b/x.pdf", fileKey: "KEY")
        // Control: the file is where the run left it.
        let good = LuskoRulesFakeUndoProbe(keys: ["/b/x.pdf": "KEY"])
        suite.expect(LuskoRuleUndo.decide(op, probe: good) == .perform(.move(from: "/b/x.pdf", to: "/a/x.pdf")), "\(n): control: put back")
        // The file at `to` is a different file (user replaced it).
        let replaced = LuskoRulesFakeUndoProbe(keys: ["/b/x.pdf": "OTHER"])
        if case .skip(let why) = LuskoRuleUndo.decide(op, probe: replaced) { suite.expect(why.contains("not the one this run moved"), "\(n): replaced: \(why)") }
        else { suite.expect(false, "\(n): a different file at the destination must be skipped") }
        // The file was moved away again.
        let gone = LuskoRulesFakeUndoProbe(keys: [:])
        if case .skip(let why) = LuskoRuleUndo.decide(op, probe: gone) { suite.expect(why.contains("no longer at"), "\(n): moved away: \(why)") }
        else { suite.expect(false, "\(n): a missing file must be skipped") }
        // The original path is occupied: never overwrite.
        let occupied = LuskoRulesFakeUndoProbe(keys: ["/b/x.pdf": "KEY", "/a/x.pdf": "NEWCOMER"])
        if case .skip(let why) = LuskoRuleUndo.decide(op, probe: occupied) { suite.expect(why.contains("already at"), "\(n): occupied: \(why)") }
        else { suite.expect(false, "\(n): an occupied original path must be skipped") }
        // No recorded identity: cannot verify, so do not act.
        var blind = op; blind.fileKey = nil
        if case .skip = LuskoRuleUndo.decide(blind, probe: good) {} else { suite.expect(false, "\(n): an op with no recorded identity is skipped") }
        // Case-only rename: from "exists" because it is the same file.
        let caseOnly = LuskoRuleJournalOp(kind: .move, from: "/a/x.pdf", to: "/a/X.pdf", fileKey: "KEY")
        let ci = LuskoRulesFakeUndoProbe(keys: ["/a/X.pdf": "KEY", "/a/x.pdf": "KEY"])
        suite.expect(LuskoRuleUndo.decide(caseOnly, probe: ci) == .perform(.move(from: "/a/X.pdf", to: "/a/x.pdf")), "\(n): a case-only rename can be reversed")
    }

    private static func kinds(_ suite: TestSuite) {
        let n = "RulesUndo.moveTrashCopyArchive"
        let probe = LuskoRulesFakeUndoProbe(keys: ["/Users/u/.Trash/x.pdf": "T", "/c/copy.pdf": "C", "/z/x.zip": "Z"])
        let trash = LuskoRuleJournalOp(kind: .trash, from: "/a/x.pdf", to: "/Users/u/.Trash/x.pdf", fileKey: "T")
        suite.expect(LuskoRuleUndo.decide(trash, probe: probe) == .perform(.move(from: "/Users/u/.Trash/x.pdf", to: "/a/x.pdf")), "\(n): trash is restored from the Trash path")
        let copy = LuskoRuleJournalOp(kind: .copy, from: "/a/copy.pdf", to: "/c/copy.pdf", fileKey: "C")
        suite.expect(LuskoRuleUndo.decide(copy, probe: probe) == .perform(.trash(path: "/c/copy.pdf")), "\(n): a copy is undone by trashing the copy")
        let zip = LuskoRuleJournalOp(kind: .archive, from: "/a/x", to: "/z/x.zip", fileKey: "Z")
        suite.expect(LuskoRuleUndo.decide(zip, probe: probe) == .perform(.trash(path: "/z/x.zip")), "\(n): an archive is undone by trashing the zip")
        var wrong = copy; wrong.fileKey = "NOT-C"
        if case .skip = LuskoRuleUndo.decide(wrong, probe: probe) {} else { suite.expect(false, "\(n): a copy that is no longer the recorded file is not trashed") }
        for kind in [LuskoRuleJournalOp.Kind.open, .reveal, .notify] {
            suite.expect(LuskoRuleUndo.decide(LuskoRuleJournalOp(kind: kind, from: "/a/x"), probe: probe) == .notUndoable, "\(n): \(kind) cannot be undone")
        }
    }

    private static func tagsLabel(_ suite: TestSuite) {
        let n = "RulesUndo.tagsAndLabelOnlyIfUnchanged"
        let probe = LuskoRulesFakeUndoProbe(keys: ["/a/x": "K"])
        probe.tagsAt["/a/x"] = ["Work", "New"]; probe.labelsAt["/a/x"] = 6
        let tags = LuskoRuleJournalOp(kind: .setTags, from: "/a/x", to: "/a/x", fileKey: "K", beforeTags: ["Work"], afterTags: ["Work", "New"])
        suite.expect(LuskoRuleUndo.decide(tags, probe: probe) == .perform(.setTags(path: "/a/x", tags: ["Work"])), "\(n): tags restored")
        probe.tagsAt["/a/x"] = ["Work", "New", "UserAdded"]
        if case .skip(let why) = LuskoRuleUndo.decide(tags, probe: probe) { suite.expect(why.contains("changed since"), "\(n): user changed the tags: \(why)") }
        else { suite.expect(false, "\(n): tags edited since the run are left alone") }
        let label = LuskoRuleJournalOp(kind: .setLabel, from: "/a/x", to: "/a/x", fileKey: "K", beforeLabel: 0, afterLabel: 6)
        suite.expect(LuskoRuleUndo.decide(label, probe: probe) == .perform(.setLabel(path: "/a/x", label: 0)), "\(n): label restored")
        probe.labelsAt["/a/x"] = 2
        if case .skip = LuskoRuleUndo.decide(label, probe: probe) {} else { suite.expect(false, "\(n): a label changed since is left alone") }
    }
}
