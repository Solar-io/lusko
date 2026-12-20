// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What the Smart Folder screens ask of the service (see FilerSmartFolders.swift). APP-ONLY. Saving writes only the `organizer.smartFolders` list of config.json,
// through the shared store, so no other key is touched. Running one reads Library and moves nothing.

import Foundation

@MainActor
extension FilerService {
    /// The Smart Folders the person saved, as they can be run, in their order.
    var smartFolders: [FilerSmartFolder] { FilerSmartFolders.valid(FilerSmartFolders.read(LuskoConfigStore.shared.document.extras)) }

    /// The ones pinned to the panel.
    var pinnedSmartFolders: [FilerSmartFolder] { FilerSmartFolders.pinned(FilerSmartFolders.read(LuskoConfigStore.shared.document.extras)) }

    func smartFolderRows(_ folder: FilerSmartFolder) async -> [FilerFileRow] {
        guard let store else { return [] }
        let embedder = self.embedder
        return await Task.detached(priority: .userInitiated) { FilerSmartFolders.results(of: folder, store: store, embedder: embedder) }.value
    }

    @discardableResult
    func saveSmartFolder(_ folder: FilerSmartFolder) -> Bool {
        var saved = false
        LuskoConfigStore.shared.mutate { document in saved = FilerSmartFolders.save(folder, into: &document.extras) }
        _ = LuskoConfigStore.shared.saveNow()
        revision &+= 1
        return saved
    }

    func removeSmartFolder(id: String) {
        LuskoConfigStore.shared.mutate { document in _ = FilerSmartFolders.remove(id: id, from: &document.extras) }
        _ = LuskoConfigStore.shared.saveNow()
        revision &+= 1
    }

    /// From the panel: Library, on that Smart Folder.
    func openSmartFolder(id: String) {
        guard let folder = smartFolders.first(where: { $0.id == id }) else { return }
        libraryModel?.openSmartFolder(folder)
        FilerNavigation.shared.page = .library
    }
}
