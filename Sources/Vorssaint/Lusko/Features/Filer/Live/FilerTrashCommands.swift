// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What the Trash buttons do (docs/lusko/WPN-FILER-REBUILD.md §0.2, Slice 9). APP-ONLY.
//
// "Move to Trash" in Inbox is the only place a `PersonApproval` for the Trash is made, and it is made on a click. A folder's Auto switch has no way here: the applier's `trash` takes
// a `PersonApproval`, which only `FilerPersonCommands.approval` makes, and Auto passes make `FolderAutoGrant`s. The daily check lists files that were too new; it moves nothing.

import AppKit
import Foundation

@MainActor
extension FilerService {
    private static func files(_ count: Int) -> String { "\(count.formatted()) file\(count == 1 ? "" : "s")" }

    /// Move to Trash: the Ready for Trash rows a person clicked. Each is judged again from the file as it is now, and a row that cannot go says why on its own row.
    func moveToTrash(proposalIDs ids: [Int64]) {
        guard let store, !applyBusy else { return }
        actionNotice = nil
        let settings = FilerTrashSettings(config.whenNothingFits)
        let approval = FilerPersonCommands.approval(what: "Moved \(Self.files(ids.count)) to the Trash")
        var items: [FilerApplyItem] = []
        var byFile: [Int64: Int64] = [:]
        for id in ids {
            guard let proposal = store.proposal(id: id), proposal.state == "open", proposal.bucket == .trash, let file = store.row(id: proposal.fileID) else { continue }
            switch FilerTrashBuilder.item(proposal: proposal, file: file, settings: settings, store: store) {
            case .success(let item): items.append(item); byFile[file.id] = proposal.id
            case .failure(let why):
                // A file used since it was listed leaves the list; any other refusal stays on the row with its reason.
                if why.text == FilerTrashBuilder.touched { store.returnToLook(id: id, why: why.text) } else { store.setProposalProblem(id: id, words: why.text) }
            }
        }
        guard !items.isEmpty else { proposalsChanged(); actionNotice = "Nothing was moved to the Trash."; return }
        applyBusy = true
        let title = "Moved \(Self.files(items.count)) to the Trash"
        Task.detached(priority: .userInitiated) {
            let result = FilerApplier(store: store).trash(items, approval: approval, title: title, source: "inbox")
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.applyBusy = false
                for fileID in result.moved { try? store.closeProposal(fileID: fileID, state: "moved") }
                for (fileID, why) in result.refused.merging(result.failed, uniquingKeysWith: { first, _ in first }) { if let proposal = byFile[fileID] { store.setProposalProblem(id: proposal, words: why) } }
                var text = result.moved.isEmpty ? "Nothing was moved to the Trash." : "Moved \(Self.files(result.moved.count)) to the Trash. History can put \(result.moved.count == 1 ? "it" : "them") back."
                if let reason = result.refused.merging(result.failed, uniquingKeysWith: { first, _ in first }).values.first { text += " \(reason)" }
                self.actionNotice = text
                self.proposalsChanged()
                self.history?.reload()
                self.revision &+= 1
            }
        }
    }

    /// The daily check, and again whenever Trash is set up, changed or turned off: files that were too new are listed once old enough, and listed ones that no longer qualify go back to Needs a look.
    func runTrashCheck() {
        guard let store else { return }
        let settings = FilerTrashSettings(config.whenNothingFits)
        Task.detached(priority: .utility) {
            let report = FilerTrashCheck.run(store: store, settings: settings)
            guard report.listed > 0 || report.returned > 0 || report.dropped > 0 else { return }
            await MainActor.run { [weak self] in self?.proposalsChanged() }
        }
    }

    /// Checks once now and then once a day, for as long as the service lives.
    func startTrashCheck() {
        runTrashCheck()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(86_400))
                guard let self else { return }
                self.runTrashCheck()
            }
        }
    }

    /// How many files of Library each wait period would list, for the sheet. A rough count that reads Library only.
    func trashCount(olderThanDays days: Int) -> Int { store?.countUntouched(olderThanDays: days) ?? 0 }
}
