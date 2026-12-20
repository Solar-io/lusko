// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Watched, the panel and History ask of the service beyond what the buttons do (docs/lusko/WPN-FILER-REBUILD.md Slices 5 and 6). APP-ONLY. Reads and navigation: nothing here moves a
// file, and a click that would still goes through `FilerApplyCommands`.

import Foundation

@MainActor
extension FilerService {
    // MARK: Auto

    /// `summary` is passed in because a row draws often and working it out reads the prompt store.
    func autoStanding(folderID: String, summary: FilerAutoSummary?) -> FilerAutoStanding {
        guard let folder = config.folders.first(where: { $0.id == folderID }) else { return .off }
        return FilerAutoStanding.of(mode: folder.mode, stopped: autoIsStopped(folderID: folderID), pinned: folder.autoVersion, latest: summary?.promptVersion, limit: summary?.perHour ?? 100)
    }

    /// What the hourly limit counts for this folder right now.
    func autoMovesThisHour(folderID: String) -> Int {
        store?.automaticMoves(folderID: folderID, since: Date().timeIntervalSince1970 - 3_600) ?? 0
    }

    /// Folders that stopped at their hourly limit, for the panel.
    var autoStoppedFolders: [FilerFolder] { config.folders.filter { $0.mode == .auto && autoIsStopped(folderID: $0.id) } }

    // MARK: stopped runs

    /// Reads which folders' newest run ended early, off the main thread.
    func refreshStoppedRuns() {
        guard let engine = preview?.runEngine else { stoppedRuns = [:]; return }
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) { engine.stoppedFolderRuns() }.value
            self?.stoppedRuns = found
        }
    }

    /// From Watched or the panel: Preview, on the folder's stopped run.
    func openStoppedRun(folderID id: String) {
        preview?.open(folderID: id, ask: false)
        FilerNavigation.shared.page = .preview
    }

    // MARK: History

    /// From Latest activity or the panel: History, on that run.
    func openHistory(run id: Int64?) {
        history?.reload()
        if let id { history?.select(id) }
        FilerNavigation.shared.page = .history
    }
}
