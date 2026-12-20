// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// `--filer-status` and `--filer-undo [run]`: read Filer's record and put a run back from a shell, without launching the app
// (docs/lusko/WPN-FILER-REBUILD.md Slice 12). They replace the `--rules-*` and `--organizer-*` flags. TEST-LINKED: Foundation, `FilerStore` and `FilerApplier`.
//
// Undo goes through the same `FilerApplier.undo` the History page uses: a file goes back only if it is still where the run left it, never onto an occupied name and never into
// a folder that is gone. synced notes are archived by the app (they need its connector), so a run's notes are named here and left for it. Quit Lusko first: two processes
// should not write one record.

import Foundation

enum FilerCLI {
    static let flags = ["--filer-status", "--filer-undo"]

    static func handles(_ arguments: [String]) -> Bool { arguments.contains { flags.contains($0) } }

    /// Returns the text to print and the exit code. `directory` is Filer's own folder (`FilerService.directory`).
    static func execute(arguments: [String], directory: URL) -> (output: String, code: Int32) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ("Filer: nothing recorded yet.", 0)
        }
        let store: FilerStore
        do { store = try FilerStore(directory: directory) } catch { return ("The Filer record cannot be opened: \(error.localizedDescription)", 1) }
        if let flag = arguments.firstIndex(of: "--filer-undo") {
            let named = arguments.dropFirst(flag + 1).first.flatMap { $0.hasPrefix("--") ? nil : $0 }
            return undo(runID: named, store: store)
        }
        return status(store: store)
    }

    private static func status(store: FilerStore) -> (output: String, code: Int32) {
        let library = store.libraryCounts()
        var lines = ["Filer: \(library.files) file\(library.files == 1 ? "" : "s") in the Library, \(library.described) described, \(library.waiting) waiting to be read"]
        lines.append("waiting for a person: \(store.openProposals().count)")
        let stamp = ISO8601DateFormatter()
        for run in store.runs(limit: 5) {
            lines.append("run \(run.id) \(stamp.string(from: Date(timeIntervalSince1970: run.startedAt))): \(run.done) of \(run.files) done"
                         + (run.undone > 0 ? ", \(run.undone) undone" : "") + (run.failed > 0 ? ", \(run.failed) failed" : "") + " (\(run.title))")
        }
        return (lines.joined(separator: "\n"), 0)
    }

    private static func undo(runID: String?, store: FilerStore) -> (output: String, code: Int32) {
        let runs = store.runs(limit: 200)
        let run: FilerRunInfo?
        if let runID {
            guard let id = Int64(runID), let found = runs.first(where: { $0.id == id }) else { return ("No run with id \(runID).", 1) }
            run = found
        } else {
            run = runs.first { $0.done > 0 }
        }
        guard let run else { return ("Nothing to undo.", 0) }
        if run.done == 0 { return ("That run has nothing left to undo.", 0) }
        let report = FilerApplier(store: store).undo(runID: run.id)
        var lines = ["Put back \(report.restored) file\(report.restored == 1 ? "" : "s") of run \(run.id) (\(run.title))."]
        lines += report.blocked.map { "left alone: \(($0.path as NSString).lastPathComponent): \($0.words)" }
        if !report.trashed.isEmpty { lines.append("sent \(report.trashed.count) cop\(report.trashed.count == 1 ? "y" : "ies") Filer made to the Trash") }
        if !report.emptyFolders.isEmpty { lines.append("\(report.emptyFolders.count) folder\(report.emptyFolders.count == 1 ? " is" : "s are") now empty (left in place)") }
        if run.notes > run.notesUndone { lines.append("\(run.notes - run.notesUndone) synced note\(run.notes - run.notesUndone == 1 ? "" : "s") from this run stay in the sync server; Undo Run in the app archives them") }
        return (lines.joined(separator: "\n"), report.blocked.isEmpty ? 0 : 1)
    }
}
