// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, the live side: the folder being scanned, the running scan, the drilled folder and the selection.
// APP-ONLY. The decisions are the pure `LuskoDU*` types; this holds the state a window shows and runs the walk OFF the
// main thread (a detached utility-priority task), handing the window throttled partial trees while it runs. The
// model is a singleton so closing and reopening the window keeps the last scan.

import AppKit
import Combine
import Foundation

enum LuskoDUViewMode: String, CaseIterable { case ring, treemap, columns }

@MainActor
final class LuskoDiskUsageModel: ObservableObject {
    static let shared = LuskoDiskUsageModel()
    /// The one inside Cleaner: a scan of its own that leaves out what Cleaner's rules exclude.
    static let cleaner = LuskoDiskUsageModel(followsRules: true)

    let followsRules: Bool
    /// The rules of the scan on the screen.
    private(set) var rules: LuskoCleanerRules?
    /// Saved rules that cannot be read stop every scan until they are fixed.
    @Published private(set) var rulesBroken = false

    init(followsRules: Bool = false) { self.followsRules = followsRules }

    @Published private(set) var root: String?
    @Published private(set) var isRunning = false
    @Published private(set) var result: LuskoDUResult?
    @Published private(set) var partial: LuskoDUProgress?
    @Published private(set) var error: String?
    @Published private(set) var history = LuskoDUHistory()
    @Published var mode: LuskoDUViewMode = .ring
    @Published var selection: String?
    @Published var expanded: Set<String> = []
    /// Rels of the "Other" groups the ring chart has opened (`node.rel + otherSuffix`).
    @Published var expandedOther: Set<String> = []
    @Published var sort = LuskoDUSort()
    @Published var columnPath: [String] = []
    @Published private(set) var message: String?
    @Published private(set) var messageIsError = false

    private var cancel: LuskoDUCancel?
    private var generation = 0
    /// Items moved to the Trash during this scan stay out of every later snapshot.
    private var trashed: [(rel: String, isDir: Bool)] = []

    // MARK: What the window shows

    var tree: LuskoDUNode? { result?.tree ?? partial?.tree }
    var topFiles: [LuskoDUFile] { result?.topFiles ?? partial?.topFiles ?? [] }
    var drill: String { history.current }
    var drillNode: LuskoDUNode? { LuskoDU.findNode(tree, drill) }
    var rootName: String {
        guard let root else { return "" }
        return root == "/" ? (Self.volumeName(root) ?? "/") : (root as NSString).lastPathComponent
    }

    var statusLine: String {
        let p = partial.map { (files: $0.files, dirs: $0.dirs, bytes: $0.bytes) }
        return LuskoDUStatus.line(running: isRunning, hasResult: result != nil, truncated: result?.truncated ?? false,
                                  stopReason: result?.stopReason, error: error, progress: p,
                                  notOpened: result?.notOpened ?? [], unreadableCount: result?.unreadableCount ?? 0)
    }

    func absolutePath(_ rel: String) -> String {
        guard let root else { return rel }
        return rel.isEmpty ? root : (root as NSString).appendingPathComponent(rel)
    }

    // MARK: Scanning

    func scan(path: String) {
        stop()
        var options = LuskoDUScanOptions()
        if followsRules {
            let saved = LuskoCleanerRuleSet.saved()
            rulesBroken = saved == nil
            guard let saved else { close(); return }
            rules = saved.rules
            options.leavesOut = LuskoDURules.leavesOut(saved, root: path)
            // With Full Disk Access nothing asks, so the totals can be the whole truth.
            options.opensProtected = Permissions.shared.fullDiskAccess
            // Without it, looking in here makes macOS ask for the photo library.
            options.alsoClosed = ["Library/Photos"]
            // The user data volume holds the home folder under a longer path; its protected folders stay closed there too.
            let volume = "/System/Volumes/Data"
            if path == volume || path.hasPrefix(volume + "/") { options.home = volume + NSHomeDirectory() }
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            error = LuskoDiskUsageStrings.notAccessible(path)
            return
        }
        root = path
        result = nil; partial = nil; error = nil; message = nil
        history.reset("")
        selection = nil; columnPath = []; expanded = []; expandedOther = []; trashed = []
        isRunning = true
        generation += 1
        let mine = generation
        let flag = LuskoDUCancel()
        cancel = flag
        Task.detached(priority: .utility) { [weak self] in
            let scanner = LuskoDUScanner(root: path, options: options, cancel: flag) { progress in
                Task { @MainActor [weak self] in self?.apply(progress: progress, generation: mine) }
            }
            let finished = scanner.run()
            await MainActor.run { [weak self] in self?.apply(result: finished, generation: mine) }
        }
    }

    func rescan() { if let root { scan(path: root) } }
    func clearMessage() { message = nil }

    /// Back to choosing a place.
    func close() {
        stop()
        generation += 1
        isRunning = false
        root = nil; result = nil; partial = nil; error = nil; message = nil
        history.reset("")
        selection = nil; columnPath = []; expanded = []; expandedOther = []; trashed = []
    }

    func stop() {
        cancel?.cancel()
        cancel = nil
    }

    private func apply(progress: LuskoDUProgress, generation g: Int) {
        guard g == generation, result == nil else { return }
        for item in trashed { removeFromSnapshot(progress, item) }
        partial = progress
    }

    private func apply(result finished: LuskoDUResult, generation g: Int) {
        guard g == generation else { return }
        var next = finished
        for item in trashed { LuskoDU.removeFromResult(&next, rel: item.rel, isDir: item.isDir) }
        result = next
        partial = nil
        isRunning = false
        cancel = nil
        // A drilled folder deeper than the final tree can't exist; fall back to the root.
        if LuskoDU.findNode(next.tree, history.current) == nil { history.reset("") }
    }

    private func removeFromSnapshot(_ progress: LuskoDUProgress, _ item: (rel: String, isDir: Bool)) {
        var wrapper = LuskoDUResult(tree: progress.tree, topFiles: progress.topFiles, truncated: false, stopReason: nil,
                                    notOpened: [], unreadable: [], unreadableCount: 0)
        LuskoDU.removeFromResult(&wrapper, rel: item.rel, isDir: item.isDir)
        // The tree nodes are edited in place; only the file list is a value.
        partial?.topFiles = wrapper.topFiles
    }

    // MARK: Navigation

    func drillInto(_ rel: String) {
        guard LuskoDU.findNode(tree, rel) != nil, history.go(rel) else { return }
        objectWillChange.send()
        selection = nil; columnPath = []
    }
    func goBack() { history.back(); objectWillChange.send(); selection = nil; columnPath = [] }
    func goForward() { history.forward(); objectWillChange.send(); selection = nil; columnPath = [] }
    func goUp() { if !drill.isEmpty { drillInto(LuskoDU.parentOf(drill)) } }

    func toggleExpanded(_ rel: String) {
        if expanded.contains(rel) { expanded.remove(rel) } else { expanded.insert(rel) }
    }

    func selectColumnItem(_ rel: String, column: Int) {
        columnPath = Array(columnPath.prefix(column)) + [rel]
        selection = rel
    }

    // MARK: Items

    func open(_ item: LuskoDUItem) {
        guard item.isReal else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: absolutePath(item.rel)))
    }

    func reveal(_ item: LuskoDUItem) {
        guard item.isReal else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: absolutePath(item.rel))])
    }

    func copyPath(_ item: LuskoDUItem) {
        guard item.isReal else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(absolutePath(item.rel), forType: .string)
    }

    func scanFolder(_ item: LuskoDUItem) {
        guard item.kind == .dir else { return }
        scan(path: absolutePath(item.rel))
    }

    /// Asks first, then moves the item to the Trash and takes it out of the tree in place (no rescan).
    func confirmAndTrash(_ item: LuskoDUItem) {
        guard let root, item.isReal else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = LuskoDiskUsageStrings.trashTitle(item.name)
        alert.informativeText = LuskoDiskUsageStrings.trashDetail(isFolder: item.kind == .dir, size: LuskoDU.formatSize(item.bytes))
        alert.addButton(withTitle: LuskoDiskUsageStrings.trashButton)
        alert.addButton(withTitle: LuskoDiskUsageStrings.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard followsRules else { trash(item, root: root); return }
        // The rules are asked again just before the move: what they keep is never removed, nor a folder around it.
        guard let saved = LuskoCleanerRuleSet.saved() else {
            rulesBroken = true
            return
        }
        let path = absolutePath(item.rel), isFolder = item.kind == .dir
        Task.detached(priority: .userInitiated) { [weak self] in
            let kept = LuskoDURules.keeps(saved, path, isFolder: isFolder)
            await self?.finishTrash(item, root: root, kept: kept)
        }
    }

    private func finishTrash(_ item: LuskoDUItem, root: String, kept: Bool) {
        guard root == self.root else { return }
        guard kept else { trash(item, root: root); return }
        message = LuskoCleanerAppsStrings.localized(L10n.shared.language).kept.replacingOccurrences(of: "%@", with: item.name)
        messageIsError = true
    }

    private func trash(_ item: LuskoDUItem, root: String) {
        switch LuskoDUTrash.moveToTrash(rel: item.rel, root: root, confirmed: true) {
        case .success:
            trashed.append((item.rel, item.kind == .dir))
            if var current = result {
                LuskoDU.removeFromResult(&current, rel: item.rel, isDir: item.kind == .dir)
                result = current
            } else if let progress = partial {
                removeFromSnapshot(progress, (item.rel, item.kind == .dir))
                objectWillChange.send()
            }
            if selection == item.rel { selection = nil }
            if drill == item.rel || drill.hasPrefix(item.rel + "/") { history.reset(LuskoDU.parentOf(item.rel)) }
            columnPath = []
            message = LuskoDiskUsageStrings.trashed(item.name)
            messageIsError = false
        case .failure(let refusal):
            message = LuskoDiskUsageStrings.refusal(refusal)
            messageIsError = true
        }
    }

    // MARK: Where to scan

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = LuskoDiskUsageStrings.pickerMessage
        panel.prompt = LuskoDiskUsageStrings.pickerPrompt
        if panel.runModal() == .OK, let url = panel.url { scan(path: url.path) }
    }

    func scanHome() { scan(path: NSHomeDirectory()) }

    /// Mounted volumes worth offering, plus the user-data volume of the system disk when it exists.
    static func volumes() -> [(name: String, path: String)] {
        var out: [(String, String)] = []
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey],
                                                         options: [.skipHiddenVolumes]) ?? []
        for url in urls {
            let name = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
            out.append((name, url.path))
        }
        if FileManager.default.fileExists(atPath: "/System/Volumes/Data") {
            out.append((LuskoDiskUsageStrings.dataVolume, "/System/Volumes/Data"))
        }
        return out
    }

    private static func volumeName(_ path: String) -> String? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeNameKey]).volumeName
    }
}
