// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// From a stored proposal or Preview row to the request the mover is given (docs/lusko/WPN-FILER-REBUILD.md Slice 5). PURE up to the library: TEST-LINKED.
//
// A row is only ever the words and values Swift already checked: a place key, a folder inside it and a name. The request is built from the PLACE THE TEMPLATE HAS NOW, not from
// a path stored with the row, so a place the person took away since the plan was made is a refusal, not a destination. The mover and the planner check the rest again.

import Foundation

enum FilerApplyBuilder {
    static var placeGone: String { LuskoToolWords.text("The place this was planned for is not in the template any more, so it was not moved.") }
    static var folderGone: String { LuskoToolWords.text("That folder does not exist, and the plan has no place to make it in. Run the folder again for a fresh plan.") }
    static var notAPlan: String { LuskoToolWords.text("This one is not a plan to file anywhere, so there is nothing to approve.") }

    /// The content SHA kept when the file was read, if that is the file as it was planned.
    private static func sha(store: FilerStore, fileKey: String, forHash: String) -> String? {
        guard let record = store.latestRecord(fileKey: fileKey), record.forHash == forHash else { return nil }
        return record.contentSHA
    }

    /// A proposal the person approved. `places` are the template's places, absolute and real. `op` is the template's mode when the proposal did not record one.
    static func item(proposal: FilerProposal, file: FilerFileRow, places: [FilerPlace], op fallback: FilerOp, store: FilerStore, shaLimit: Int64 = 2_147_483_648) -> Result<FilerApplyItem, FilerRefusal> {
        guard proposal.bucket == .file || proposal.bucket == .archive, proposal.problem == nil, let directory = proposal.destDir, !directory.isEmpty else { return .failure(.words(notAPlan)) }
        let name = proposal.newName ?? proposal.fileName
        let op: FilerOp = proposal.op == FilerOp.copy.rawValue ? .copy : (proposal.op == FilerOp.move.rawValue ? .move : fallback)
        var placePath = "", folder = ""
        if proposal.destPlace.isEmpty || proposal.destEdited {
            // A destination the person chose (or one an older build proposed): an existing folder is its own place. A new folder must sit inside a template place.
            if FilerDiscovery.isDirectory(directory) {
                placePath = FilerDiscovery.realPath(directory)
            } else if let place = places.first(where: { FilerRelativePath.contains(place: $0.path, path: directory) }) {
                placePath = place.path
                folder = String(directory.dropFirst(place.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else { return .failure(.words(folderGone)) }
        } else {
            guard let place = places.first(where: { $0.key == proposal.destPlace }) else { return .failure(.words(placeGone)) }
            placePath = place.path
            folder = proposal.destRel
        }
        let request = FilerMoveRequest(fileID: file.id, fromPath: file.path, fileKey: file.fileKey, forHash: proposal.forHash, contentSHA: sha(store: store, fileKey: file.fileKey, forHash: proposal.forHash),
                                       placePath: placePath, folder: folder, name: name, op: op, shaLimit: shaLimit)
        return .success(FilerApplyItem(request: request, name: file.name, description: proposal.description, proposalID: proposal.id, placeName: (placePath as NSString).lastPathComponent, folderID: file.folderID))
    }

    /// The ticked, placed rows of a Preview run. A row that waits, has a problem or is not ticked is not asked about. `refused` says why a ticked row could not become a request.
    static func items(rows: [FilerPlanRow], fileIDs: Set<Int64>, places: [FilerPlace], op: FilerOp, store: FilerStore, shaLimit: Int64 = 2_147_483_648) -> (items: [FilerApplyItem], refused: [Int64: String]) {
        var items: [FilerApplyItem] = []
        var refused: [Int64: String] = [:]
        for row in rows where fileIDs.contains(row.fileID) {
            // A note alone files nothing: the notes half of an approval takes it.
            if row.noteOnly { continue }
            guard row.doing == .place, row.problem == nil, row.destination != nil else { refused[row.fileID] = notAPlan; continue }
            guard let place = places.first(where: { $0.key == row.placeKey }) else { refused[row.fileID] = placeGone; continue }
            let request = FilerMoveRequest(fileID: row.fileID, fromPath: row.fromPath, fileKey: row.fileKey, forHash: row.forHash, contentSHA: sha(store: store, fileKey: row.fileKey, forHash: row.forHash),
                                           placePath: place.path, folder: row.folder, name: row.name, op: op, shaLimit: shaLimit)
            items.append(FilerApplyItem(request: request, name: row.originalName, description: row.summary, placeName: (place.path as NSString).lastPathComponent, folderID: store.row(id: row.fileID)?.folderID))
        }
        return (items, refused)
    }
}
