// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Library page's state (docs/lusko/filer-design/Library.dc.html; docs/lusko/WPN-FILER-REBUILD.md §8, decision 11). APP-ONLY. Search is local and comes first; the provider's "Why it came
// up" arrives after, for the top results, a moment after typing stops, and is dropped if the search has changed by then. Reading a row touches no file: only the page's own buttons do.

import AppKit
import Foundation

@MainActor
final class FilerLibraryModel: ObservableObject {
    @Published var query = "" {
        didSet { if smartFolder != nil, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { smartFolder = nil } }
    }
    /// A Smart Folder is open: its files are listed in place of a search.
    @Published private(set) var smartFolder: FilerSmartFolder?
    @Published private(set) var rows: [FilerFileRow] = []
    /// Index in `rows` where matches by meaning start.
    @Published private(set) var relatedStart = 0
    @Published private(set) var loaded = false
    @Published private(set) var footer = ""
    @Published private(set) var selectedID: Int64?
    @Published private(set) var why: [Int64: String] = [:]
    @Published var notice: String?

    private let service: FilerService
    private var asked = ""
    private var asking: Task<Void, Never>?

    init(service: FilerService) { self.service = service }

    var selected: FilerFileRow? { rows.first { $0.id == selectedID } ?? rows.first }
    var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// One line of the list.
    enum Item: Identifiable {
        case head(String, count: Int)
        case row(FilerFileRow)

        var id: String {
            switch self {
            case .head(let title, _): return "head." + title
            case .row(let row): return "row.\(row.id)"
            }
        }
    }

    /// What is on screen. With nothing searched, one list; with a search, what matched by word and what is only close.
    var items: [Item] {
        if let folder = smartFolder { return rows.isEmpty ? [] : [Item.head(folder.title, count: rows.count)] + rows.map(Item.row) }
        return itemsForSearch
    }

    private var itemsForSearch: [Item] { FilerLibraryLook.sections(rows: rows, relatedStart: relatedStart, searching: searching).flatMap { section in [Item.head(section.title, count: section.rows.count)] + section.rows.map(Item.row) } }

    /// Why a row came up: what the provider said, or which words matched. Empty when nothing was searched.
    func whyWords(_ row: FilerFileRow) -> String {
        guard searching else { return "" }
        return why[row.id] ?? FilerWhyPrompt.matchedWords(query: query, row: row)
    }

    func openSmartFolder(_ folder: FilerSmartFolder?) {
        query = ""
        smartFolder = folder
        selectedID = nil
    }

    func reload() async {
        let wanted = query
        let folder = smartFolder
        let found: (rows: [FilerFileRow], relatedStart: Int, total: Int)
        if let folder {
            let rows = await service.smartFolderRows(folder)
            found = (rows, rows.count, rows.count)
        } else {
            found = await service.library(query: wanted)
        }
        guard wanted == query, folder == smartFolder else { return }
        rows = found.rows
        relatedStart = found.relatedStart
        loaded = true
        if selectedID == nil || !rows.contains(where: { $0.id == selectedID }) { selectedID = rows.first?.id }
        footer = await service.libraryFooter()
        ask()
    }

    func select(_ id: Int64) {
        selectedID = id
        notice = nil
    }

    func move(_ step: Int) {
        guard let current = rows.firstIndex(where: { $0.id == selected?.id }) else { return }
        let next = current + step
        if rows.indices.contains(next) { select(rows[next].id) }
    }

    func clear() { query = "" }

    // MARK: why it came up

    /// One request for one set of results, and none while typing goes on. A failure is silent: the matched words are already on screen.
    private func ask() {
        guard searching else { asking?.cancel(); asked = ""; why = [:]; return }
        let settings = service.librarySettings
        let chosen = FilerWhyPrompt.items(rows, settings: settings)
        let key = query + "\n" + chosen.map { String($0.id) }.joined(separator: ",")
        guard key != asked else { return }
        asked = key
        why = [:]
        asking?.cancel()
        guard settings.why, !chosen.isEmpty else { return }
        let wanted = query
        asking = Task { [weak self, service] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            let answers = await service.explainResults(query: wanted, rows: chosen, settings: settings)
            guard !Task.isCancelled, let self, self.query == wanted else { return }
            self.why = answers
        }
    }

    // MARK: what the buttons do

    /// The person's words replace Filer's. An open proposal for this file is decided again from them, and nothing moves.
    func correct(_ row: FilerFileRow, to text: String) -> Bool {
        guard let store = service.store else { return false }
        switch store.correctRecord(fileID: row.id, text: text) {
        case .refused(let why):
            notice = why
            return false
        case .saved:
            notice = nil
            if store.openProposal(fileID: row.id) != nil { service.redecide(fileID: row.id) }
            service.revision &+= 1
            return true
        }
    }

    func showInFinder(_ row: FilerFileRow) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)])
    }

    func open(_ row: FilerFileRow) {
        guard LuskoOpenPolicy.mayOpen(path: row.path) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: row.path))
    }
}

extension FilerService {
    var librarySettings: FilerLibrarySettings { config.library ?? FilerLibrarySettings() }

    /// The line under Library, from the rows themselves. Off the main thread.
    func libraryFooter() async -> String {
        guard let store else { return "" }
        let folders = config.folders.count
        return await Task.detached(priority: .utility) {
            let counts = store.libraryCounts()
            return FilerLibraryLook.footer(files: counts.files, described: counts.described, waiting: counts.waiting, folders: folders)
        }.value
    }

    /// Decision 11, through the same gate as everything else. Empty when AI is off, there is no provider, the search must not leave, or the provider failed.
    func explainResults(query: String, rows: [FilerFileRow], settings: FilerLibrarySettings) async -> [Int64: String] {
        guard let provider = providerBox.value.text else { return [:] }
        return await Task.detached(priority: .utility) {
            guard let request = FilerWhyPrompt.request(query: query, rows: rows, settings: settings) else { return [:] }
            guard let response = try? await provider.complete(request) else { return [:] }
            return FilerWhyPrompt.parse(response.json, asked: rows)
        }.value
    }
}
