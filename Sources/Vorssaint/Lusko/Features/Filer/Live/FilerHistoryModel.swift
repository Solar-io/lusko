// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The History page's state (docs/lusko/WPN-FILER-REBUILD.md Slice 5): every run Filer made, newest first, with its files, and Undo Run and Redo. APP-ONLY. The model reads the library
// and asks the service to undo or redo; it moves nothing itself. Whether a file CAN be put back is worked out when a run is opened, from the disk, never stored.

import AppKit
import Combine
import Foundation

@MainActor
final class FilerHistoryModel: ObservableObject {
    typealias Line = FilerHistoryLine

    @Published private(set) var days: [FilerHistoryDay] = []
    @Published private(set) var selectedID: Int64?
    @Published private(set) var lines: [Line] = []
    /// Folders the run on screen made that are empty again (decision 18).
    @Published private(set) var emptyFolders: [FilerHistoryFolder] = []
    /// Something that needs saying about the run on screen, beyond its rows and the status line.
    @Published var notice: String?
    @Published var busy = false
    /// Undo Run and Redo are done by the service, which owns the mover.
    var onUndo: ((Int64) -> Void)?
    var onRedo: ((Int64) -> Void)?

    private let store: FilerStore
    private let home: String
    private var loading: Task<Void, Never>?
    /// Why the last Undo could not put a file back, by row. The disk alone cannot always say (a move macOS refused), and the row is where a reason belongs. Kept while that run is on screen.
    private var attempted: [Int64: String] = [:]

    init(store: FilerStore, home: String = NSHomeDirectory()) {
        self.store = store
        self.home = home
    }

    var runs: [FilerHistoryRun] { days.flatMap(\.runs) }
    var isEmpty: Bool { days.isEmpty }
    var selected: FilerHistoryRun? { runs.first { $0.id == selectedID } }
    var newest: FilerHistoryRun? { days.first?.runs.first }

    func reload() {
        let now = Date()
        days = FilerHistoryLook.days(store.runs(limit: 200).map { FilerHistoryLook.run($0, now: now) }, now: now)
        if let selectedID, runs.contains(where: { $0.id == selectedID }) { loadLines(selectedID) } else { select(newest?.id) }
    }

    func select(_ id: Int64?) {
        notice = nil
        attempted = [:]
        selectedID = id
        lines = []
        emptyFolders = []
        if let id { loadLines(id) }
    }

    /// Up and down through the list.
    func selectNeighbour(_ step: Int) {
        let list = runs
        guard let at = list.firstIndex(where: { $0.id == selectedID }) else { select(list.first?.id); return }
        select(list[min(max(at + step, 0), list.count - 1)].id)
    }

    private func loadLines(_ id: Int64) {
        loading?.cancel()
        let store = self.store
        let home = self.home
        let attempted = self.attempted
        loading = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { () -> (lines: [Line], empty: [FilerHistoryFolder]) in
                let applier = FilerApplier(store: store)
                var made = Set<String>()
                let lines = store.runFiles(runID: id).map { file -> Line in
                    if file.state == "undone" { made.formUnion(file.decoded?.createdFolders ?? []) }
                    // As `FilerApplier.redoItems` has it: a note is not made twice, and the Trash needs a fresh click.
                    let redoable = file.state == "undone" && !["mapping", "note", "trash"].contains(file.op) && FilerDiscovery.exists(file.fromPath) && !FilerDiscovery.exists(file.toPath)
                    return FilerHistoryLook.line(file, blocked: applier.undoStatus(of: file) ?? (file.state == "done" ? attempted[file.id] : nil), redoable: redoable, home: home)
                }
                let empty = made.sorted().filter { FilerDiscovery.isDirectory($0) && ((try? FileManager.default.contentsOfDirectory(atPath: $0))?.isEmpty ?? false) }
                return (lines, empty.map { FilerHistoryFolder(path: $0, shown: FilerInboxLayout.displayPath($0, home: home)) })
            }.value
            guard !Task.isCancelled, let self, self.selectedID == id else { return }
            self.lines = FilerHistoryLook.ordered(built.lines)
            self.emptyFolders = built.empty
        }
    }

    func undo(_ id: Int64) {
        guard !busy else { return }
        notice = nil
        attempted = [:]
        busy = true
        onUndo?(id)
    }

    func redo(_ id: Int64) {
        guard !busy else { return }
        notice = nil
        busy = true
        onRedo?(id)
    }

    /// The service finished an undo or a redo. The status line says what happened, so the page speaks only when something went wrong: `problem` is that, and `blocked` is why each
    /// file stayed, by row. `show` is a run to go to.
    func finished(problem: String? = nil, blocked: [Int64: String] = [:], show: Int64? = nil) {
        busy = false
        attempted = blocked
        reload()
        if let show { select(show) }
        notice = problem
    }

    /// Shows the file in Finder, where it is now, or the nearest folder that is left.
    func show(_ line: Line) { Self.reveal(FilerDiscovery.exists(line.whereItIs) ? line.whereItIs : line.toPath) }

    func show(_ folder: FilerHistoryFolder) { Self.reveal(folder.path) }

    private static func reveal(_ path: String) {
        var target = path
        while !target.isEmpty, target != "/", !FilerDiscovery.exists(target) { target = (target as NSString).deletingLastPathComponent }
        guard !target.isEmpty, target != "/" else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: target)])
    }
}
