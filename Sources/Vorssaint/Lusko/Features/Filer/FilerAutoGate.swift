// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Auto gate (docs/lusko/WPN-FILER-REBUILD.md §0.7, §0.11). PURE and TEST-LINKED: Foundation only.
//
// A folder's switch means "do what the template proposes". This is the only code that can turn one proposed row into permission to move it without a person, and it
// takes only values Swift worked out: the folder's settings, the run's hash, the row after every check, the disk and the clock. It takes no field the model can use
// to vouch for itself (`sure` is not an input, and neither is anything a reply says about its own certainty). Every condition is required; the first that fails is the
// answer, in plain words, and the row waits in Inbox.

import Foundation

/// Permission to move one file, from a folder's Auto switch. Only `FilerAutoGate` can make it.
struct FolderAutoGrant: Sendable, Equatable {
    let folderID: String
    /// The prompt version the switch was turned on with.
    let promptVersion: Int?
    let at: Date

    fileprivate init(folderID: String, promptVersion: Int?, at: Date) {
        self.folderID = folderID
        self.promptVersion = promptVersion
        self.at = at
    }
}

enum FilerAutoGate {
    struct Input: Sendable {
        var folder: FilerFolder
        /// Filer as a whole is paused (Pause All).
        var filerPaused = false
        /// The folder stopped itself after its hourly limit, until someone presses Resume.
        var stopped = false
        /// The file arrived after the folder was watched. A file that was already there only counts when the folder's `autoExisting` is on (decision 30).
        var isArrival = true
        /// The hash the run was planned under, and the hash the folder's template makes at the prompt version the switch was turned on with.
        var runPlanHash = ""
        var folderPlanHash = ""
        /// The state of the record the row was made from.
        var readState = ""
        var row: FilerPlanRow
        /// The places of the template, absolute.
        var places: [FilerPlace]
        var registry: FilerActionRegistry = .standard
        /// Kinds the template lets run unattended although the kind itself waits (a synced note, with the template's `autoNotes` on).
        var autoKinds: Set<String> = []
        /// Whether something already sits at the final path.
        var destinationTaken = false
        /// Moves this folder made on its own in the last hour, and the limit.
        var movesInLastHour = 0
        var limit = 100
        var now = Date()
    }

    enum Waits: Error, Equatable, Sendable {
        case switchOff, paused, stopped, existingFile, planChanged, notRead, rowHasProblem, rowWaits, actionNeedsYou(String), outsideThePlaces, nameTaken, hourlyLimit

        /// Plain words for the Inbox row.
        var words: String {
            switch self {
            case .switchOff: return LuskoToolWords.text("This folder's Auto switch is off.")
            case .paused: return LuskoToolWords.text("Filer or this folder is paused.")
            case .stopped: return LuskoToolWords.text("This folder stopped itself at its hourly limit. Resume it to carry on.")
            case .existingFile: return LuskoToolWords.text("This file was already here before Auto, so it waits for you.")
            case .planChanged: return LuskoToolWords.text("The prompt or template changed since Auto was turned on for this folder. Update the folder to use the new one.")
            case .notRead: return LuskoToolWords.text("Filer could only read its name, or could not send it, so it waits for you.")
            case .rowHasProblem: return LuskoToolWords.text("Filer's answer for this file had a problem, so it waits for you.")
            case .rowWaits: return LuskoToolWords.text("Filer left this one for you.")
            case .actionNeedsYou(let kind): return String(format: LuskoToolWords.text("The %@ action always waits for you."), "\(kind)")
            case .outsideThePlaces: return LuskoToolWords.text("The place it would go is not one of this template's places.")
            case .nameTaken: return LuskoToolWords.text("A file with that name is already there.")
            case .hourlyLimit: return LuskoToolWords.text("This folder reached its limit for the hour.")
            }
        }
    }

    /// The grant, or why the row waits.
    static func decide(_ input: Input) -> Result<FolderAutoGrant, Waits> {
        let folder = input.folder
        guard folder.mode == .auto else { return .failure(.switchOff) }
        guard !folder.paused, !input.filerPaused else { return .failure(.paused) }
        guard !input.stopped else { return .failure(.stopped) }
        guard input.isArrival || folder.autoExisting else { return .failure(.existingFile) }
        guard !input.runPlanHash.isEmpty, input.runPlanHash == input.folderPlanHash else { return .failure(.planChanged) }
        guard input.readState == FilerReadState.content || input.readState == FilerReadState.listing else { return .failure(.notRead) }
        let row = input.row
        guard row.problem == nil else { return .failure(.rowHasProblem) }
        guard row.doing == .place else { return .failure(.rowWaits) }
        // Every kind the reply named, and every kind its row was planned with, must be one that may run unattended. A kind the registry does not know is not.
        for kind in Set(row.actions + row.planned.map(\.kind)) where input.registry.kind(kind)?.unattended != true && !input.autoKinds.contains(kind) { return .failure(.actionNeedsYou(kind)) }
        // A note alone has no file to move, so there is no place, name or limit to check: it needs the switch, the plan, the read and the kind's permission, all above.
        if row.noteOnly { return .success(FolderAutoGrant(folderID: folder.id, promptVersion: folder.autoVersion, at: input.now)) }
        guard let destination = row.destination, row.directory != nil else { return .failure(.rowWaits) }
        guard input.places.contains(where: { $0.key == row.placeKey && FilerRelativePath.contains(place: $0.path, path: destination) }) else { return .failure(.outsideThePlaces) }
        guard !input.destinationTaken else { return .failure(.nameTaken) }
        guard input.movesInLastHour < max(0, input.limit) else { return .failure(.hourlyLimit) }
        return .success(FolderAutoGrant(folderID: folder.id, promptVersion: folder.autoVersion, at: input.now))
    }

    static func allows(_ input: Input) -> FolderAutoGrant? {
        if case .success(let grant) = decide(input) { return grant }
        return nil
    }
}
