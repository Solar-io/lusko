// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer, the live side: the list of items, the rules, the preview and the run. APP-ONLY. All decisions are
// the pure `LuskoRenamer*` types; this holds the state a window shows and carries the work out off the main
// thread. The model is a singleton so closing and reopening the window keeps the list and the Undo.

import AppKit
import Combine
import Foundation

@MainActor
final class LuskoRenamerModel: ObservableObject {
    static let shared = LuskoRenamerModel()

    @Published private(set) var items: [LuskoRenamerItem] = []
    @Published var rules = LuskoRenamerRules() { didSet { refreshPlan() } }
    @Published private(set) var plan = LuskoRenamerPlan(entries: [], ruleError: nil)
    @Published private(set) var lastRecord: LuskoRenamerRecord?
    @Published private(set) var isWorking = false
    /// What the last action did, shown under the list.
    @Published private(set) var message: String?
    @Published private(set) var messageIsError = false

    private let disk = LuskoRenamerDisk()
    private let store: LuskoRenamerUndoStore

    init() {
        let url = LuskoConfigPaths.containerURL
            .appendingPathComponent("Renamer", isDirectory: true)
            .appendingPathComponent("last-batch.json")
        store = LuskoRenamerUndoStore(fileURL: url)
        lastRecord = store.load()
        if let problem = store.readProblem() { Self.log("The undo history could not be read: \(problem)") }
    }

    /// Self-support log. Never a file name from the list.
    private static func log(_ message: String) { LuskoAppLog.shared.add("renamer", message) }

    // MARK: Items

    /// Adds files and folders, skipping any already in the list. Items are listed in name order within one add.
    func add(urls: [URL]) {
        var known = Set(items.map(\.path))
        var fresh: [LuskoRenamerItem] = []
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let path = url.standardizedFileURL.path
            guard known.insert(path).inserted, let item = Self.item(atPath: path) else { continue }
            fresh.append(item)
        }
        guard !fresh.isEmpty else { return }
        items += fresh
        message = nil
        refreshPlan()
    }

    /// Adds what is directly inside a folder (not hidden items).
    func addContents(of folder: URL) {
        do {
            add(urls: try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))
        } catch {
            Self.log("A folder could not be listed (\((error as NSError).domain) \((error as NSError).code)).")
        }
    }

    func remove(path: String) {
        items.removeAll { $0.path == path }
        refreshPlan()
    }

    func clear() {
        items = []
        message = nil
        refreshPlan()
    }

    func addFinderSelection() {
        let source = """
        tell application "Finder"
            set picked to selection as alias list
            set lines to {}
            repeat with one in picked
                set end of lines to POSIX path of one
            end repeat
            return lines
        end tell
        """
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return }
        let result = script.executeAndReturnError(&error)
        if let error {
            Self.log("Reading the Finder selection failed (AppleScript error \(error[NSAppleScript.errorNumber] ?? "unknown")).")
            show(LuskoRenamerStrings.finderFailed, isError: true)
            return
        }
        let paths = LuskoRenamerFinderList.paths(from: result)
        if paths.isEmpty {
            show(LuskoRenamerStrings.finderNothing, isError: false)
            return
        }
        add(urls: paths.map { URL(fileURLWithPath: $0) })
    }

    // MARK: Preview

    func refreshPlan() {
        plan = LuskoRenamerPlanner.make(items: items, rules: rules, fileSystem: disk)
        if let error = plan.ruleError {
            message = LuskoRenamerStrings.badPattern(error)
            messageIsError = true
        } else if messageIsError, message?.hasPrefix(LuskoRenamerStrings.badPattern("")) == true {
            message = nil
        }
    }

    // MARK: Run and undo

    func run() {
        guard plan.canRun, !isWorking else { return }
        isWorking = true
        let plan = self.plan
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                LuskoRenamerRunner.run(plan, fileSystem: LuskoRenamerDisk())
            }.value
            self?.finish(outcome, undoing: false)
        }
    }

    func undo() {
        guard let record = lastRecord, !isWorking else { return }
        isWorking = true
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                LuskoRenamerRunner.undo(record, fileSystem: LuskoRenamerDisk())
            }.value
            self?.finish(outcome, undoing: true)
        }
    }

    private func finish(_ outcome: LuskoRenamerOutcome, undoing: Bool) {
        isWorking = false
        switch outcome {
        case .done(let record):
            if undoing {
                // `record` is the reversal; the stored batch is the one that was offered.
                var failure: String?
                if let undone = lastRecord {
                    do { try store.remove(undone) } catch { failure = error.localizedDescription }
                    if let failure { Self.log("The undo history could not be updated: \(failure)") }
                }
                // Never offer the batch just undone again, even if the file still lists it.
                lastRecord = failure == nil ? store.load() : nil
                show(failure.map(LuskoRenamerStrings.undoNotKept) ?? LuskoRenamerStrings.undone(record.count),
                     isError: failure != nil)
                items = items.compactMap { Self.item(atPath: $0.path) }
            } else {
                var failure: String?
                do { try store.save(record) } catch { failure = error.localizedDescription }
                if let failure { Self.log("The undo history could not be saved: \(failure)") }
                lastRecord = record
                show(failure.map(LuskoRenamerStrings.undoNotKept) ?? LuskoRenamerStrings.renamed(record.count),
                     isError: failure != nil)
                // The rules are spent: left in place, Rename would stay armed and apply them twice.
                rules = LuskoRenamerRules()
                let moved = Dictionary(uniqueKeysWithValues: record.levels.flatMap { $0 }.map { ($0.from, $0.to) })
                items = items.compactMap { Self.item(atPath: moved[$0.path] ?? $0.path) }
            }
        case .failed(let failure):
            Self.log("\(undoing ? "Undo" : "Rename"): \(failure.logLine)")
            var text = failure.message
            if !failure.stuck.isEmpty {
                text += "\n" + failure.stuck.map { String(format: LuskoToolWords.text("%@ should be %@"), $0.from, $0.to) }.joined(separator: "\n")
            }
            show(text, isError: true)
        }
        refreshPlan()
    }

    private func show(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }

    // MARK: Reading an item

    static func item(atPath path: String) -> LuskoRenamerItem? {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                         .creationDateKey, .contentModificationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isLink = values.isSymbolicLink ?? false
        return LuskoRenamerItem(path: path,
                                isDirectory: (values.isDirectory ?? false) && !isLink,
                                isPackage: values.isPackage ?? false,
                                created: values.creationDate,
                                modified: values.contentModificationDate)
    }
}
