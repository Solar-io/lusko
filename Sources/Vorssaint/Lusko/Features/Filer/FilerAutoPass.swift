// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// One fit pass through the Auto gate (docs/lusko/WPN-FILER-REBUILD.md §0.11). PURE up to the library: TEST-LINKED.
//
// The part of Auto the screens do not decide: every row of a pass is judged by `FilerAutoGate` on values Swift worked out, and what comes out is the files that may move, with the
// grant that lets the mover act on each, and the reason every other row waits for a person. The service only carries the plan out.

import Foundation

enum FilerAutoPass {
    static var trashWaits: String { LuskoToolWords.text("Trash always waits for you, in an automatic folder too.") }

    struct Plan {
        /// The files the gate let through, each with the grant that lets the mover act on it.
        var pairs: [(item: FilerApplyItem, grant: FilerGrant)] = []
        /// File id to the proposal that stands for it, for closing it once it has moved.
        var proposals: [Int64: Int64] = [:]
        /// Proposal id to why it waits for a person.
        var waits: [Int64: String] = [:]
        /// The rows the gate let through that make a synced note, each with the grant that lets a note be made. Their drafts were written before the gate looked.
        var notes: [(row: FilerPlanRow, grant: FilerGrant)] = []
        /// The hourly limit was reached: the folder stops until someone resumes it.
        var stopFolder = false
    }

    /// Judges every row of a fit pass. `folderPlanHash` is the hash of the folder's plan as it stands now at the prompt version its switch was turned on with. A folder whose
    /// switch is off gets no pair at all: the gate says so for each row, and every row waits in Inbox.
    static func plan(fit: FilerFitResult, folder: FilerFolder, folderPlanHash: String, filerPaused: Bool, stopped: Bool, movesInLastHour: Int, store: FilerStore, now: Date = Date(),
                     exists: (String) -> Bool = { FilerDiscovery.exists($0) }) -> Plan {
        var plan = Plan()
        let places = fit.setup.allPlaces()
        var halted = stopped
        let op: FilerOp = fit.setup.apply == "move" ? .move : .copy
        for row in fit.rows {
            guard let proposalID = fit.proposals[row.fileID] else { continue }
            // Trash always waits for a click (§0.2, Slice 9), whatever else is true of the file. The gate would say no too (the row has no place); this says it first, in its own words.
            if store.proposal(id: proposalID)?.bucket == .trash { plan.waits[proposalID] = trashWaits; continue }
            var input = FilerAutoGate.Input(folder: folder, row: row, places: places)
            input.filerPaused = filerPaused
            input.stopped = halted
            input.isArrival = !fit.existing.contains(row.fileID)
            input.runPlanHash = fit.planHash
            input.folderPlanHash = folderPlanHash
            input.readState = fit.readStates[row.fileID] ?? ""
            input.destinationTaken = row.destination.map { exists($0) } ?? false
            input.movesInLastHour = movesInLastHour + plan.pairs.count
            input.limit = fit.setup.organize.autoPerHour
            input.now = now
            if fit.setup.organize.autoNotes { input.autoKinds = [FilerSyncNoteAction.id] }
            switch FilerAutoGate.decide(input) {
            case .success(let grant):
                if row.noteAction != nil { plan.notes.append((row, .auto(grant))) }
                // A note alone moves nothing.
                if row.noteOnly { plan.proposals[row.fileID] = proposalID; continue }
                let built = FilerApplyBuilder.items(rows: [row], fileIDs: [row.fileID], places: places, op: op, store: store, shaLimit: fit.setup.read.hashLimitBytes)
                guard let item = built.items.first else { plan.waits[proposalID] = built.refused[row.fileID] ?? FilerApplyBuilder.notAPlan; continue }
                plan.pairs.append((item, .auto(grant)))
                plan.proposals[row.fileID] = proposalID
            case .failure(let waits):
                if waits == .hourlyLimit { halted = true; plan.stopFolder = true }
                plan.waits[proposalID] = waits.words
            }
        }
        return plan
    }
}
