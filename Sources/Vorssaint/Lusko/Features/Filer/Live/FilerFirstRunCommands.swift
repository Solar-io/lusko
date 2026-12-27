// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// First Run and Start Over, on the service (docs/lusko/WPN-FILER-REBUILD.md Slice 10). APP-ONLY. Counts and looks happen off the main thread. Nothing here reads a file's content or
// moves one: finishing hands two folders to Workbench, and Start Over changes configuration and rows.

import Foundation

@MainActor
extension FilerService {
    /// Called once, when the library has opened.
    func openFirstRunIfDue() {
        guard firstRun == nil, let store else { return }
        let runs = store.planRuns(purpose: FilerWorkbench.purpose, limit: 1).count + store.planRuns(purpose: FilerFolderRun.purpose, limit: 1).count
        guard FilerFirstRun.isDue(marker: store.meta(FilerFirstRun.metaKey), config: config, proposals: store.openProposalCount(), runs: runs) else { return }
        showFirstRun()
    }

    /// Opens First Run on what Workbench already holds, so Set Up Again shows the folders chosen last time.
    func showFirstRun() {
        store?.setMeta(FilerFirstRun.metaKey, FilerFirstRun.open)
        let appSupport = LuskoConfigPaths.containerURL.path
        let timeout = config.read.folderTimeout
        firstRun = FilerFirstRunModel(folder: workbench?.setup.folder ?? "", output: workbench?.setup.output ?? "", count: { path, done in
            Task { @MainActor in
                done(await Task.detached(priority: .userInitiated) { Self.firstRunCount(path: path, appSupport: appSupport, timeout: timeout) }.value)
            }
        }, look: { path, done in
            Task { @MainActor in
                done(await Task.detached(priority: .userInitiated) { Self.firstRunLook(path: path, appSupport: appSupport, timeout: timeout) }.value)
            }
        })
    }

    private nonisolated static func firstRunCount(path: String, appSupport: String, timeout: TimeInterval) -> FilerFirstRunCount {
        if let why = FilerFolderPolicy.refusal(path: path, appSupport: appSupport) { return FilerFirstRunCount(problem: String(format: LuskoToolWords.text("Filer can't read this folder: %@."), "\(why)")) }
        let counted = FilerDiscovery.count(root: FilerDiscovery.realPath(LuskoRulePaths.expand(path)), stallAfter: timeout)
        return FilerFirstRunCount(count: counted.count, capped: counted.capped, problem: counted.stalled)
    }

    private nonisolated static func firstRunLook(path: String, appSupport: String, timeout: TimeInterval) -> FilerFirstRunOutputLook {
        if let why = FilerTemplatePolicy.placeRefusal(path: path, appSupport: appSupport) { return FilerFirstRunOutputLook(problem: String(format: LuskoToolWords.text("Filer can't use this folder: %@."), "\(why)")) }
        let root = FilerDiscovery.realPath(LuskoRulePaths.expand(path))
        guard let folders = FilerPlaceTree.folders(in: FilerPlace(key: "o1", path: root), limit: 2_000, stallAfter: timeout) else {
            return FilerFirstRunOutputLook(problem: FilerDiscovery.stallWords(path: root, seconds: timeout))
        }
        let counted = FilerDiscovery.count(root: root, stallAfter: timeout)
        return FilerFirstRunOutputLook(folders: folders.count, files: counted.count, problem: counted.stalled)
    }

    /// Every way out of First Run ends here: Workbench, with the prompt loaded and whatever was chosen. A step left empty is asked for there, and a provider that is not ready says so there.
    /// `landing` is Workbench for every way out except "Continue without AI", which goes where the local path starts.
    func finishFirstRun(landing: FilerPage = .workbench) {
        store?.setMeta(FilerFirstRun.metaKey, FilerFirstRun.done)
        if let run = firstRun {
            if !run.folder.isEmpty { workbench?.chooseFolder(run.folder) }
            if !run.output.isEmpty { workbench?.chooseOutput(run.output) }
        }
        // The model the provider step said "is set up" is the one Workbench runs; it may still hold the on-device one from before any was added.
        if providerSummary.ready, let confirmed = effectiveConfig.ai.textProvider { workbench?.chooseProvider(confirmed) }
        firstRun = nil
        FilerNavigation.shared.page = landing
    }

    /// What Start Over would remove, for its confirm. nil means there is nothing to lose.
    var startOverLoss: String? { FilerFirstRun.startOverLoss(config: config, proposals: store?.openProposalCount() ?? 0) }

    /// No rules, no folders, no proposals, and First Run from the top. Files are never touched, and providers, prompts, templates and History stay.
    func startOver() {
        workbench?.stop()
        preview?.stop()
        mutateConfig { $0 = FilerFirstRun.startingOver($0) }
        store?.clearDecisions()
        workbench?.forgetChoices()
        proposalsChanged()
        showFirstRun()
    }
}
