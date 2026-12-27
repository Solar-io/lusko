// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer: batch rename files and folders with a live preview and a one-click undo, batch by batch.
// The descriptor, the strings and the persisted undo record.
//
// Ships ON by default: it needs no permission and does nothing until a batch is run. `settingsPageID` is a
// CLAIM made good by `Surface/LuskoRenamerSurface.swift`; the window is the module's `LuskoAppSurface`.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob): Foundation only. `Live/` and `Surface/` are app-only.

import Foundation

enum LuskoRenamerFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "renamer",
        group: .tools,
        symbolName: "pencil.line",
        title: LuskoRenamerStrings.title,
        summary: LuskoRenamerStrings.summary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: true,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "renamer",
        panelSectionID: nil,
        isInstanced: false)
}

/// Every batch not yet undone, kept on disk so Undo still works after the app restarts. Newest last.
struct LuskoRenamerUndoStore {
    static let limit = 50
    let fileURL: URL

    /// The batch Undo would reverse.
    func load() -> LuskoRenamerRecord? { (try? all())?.last }

    /// Why the history on disk cannot be read, or nil. For the app log.
    func readProblem() -> String? {
        do { _ = try all(); return nil } catch { return error.localizedDescription }
    }

    /// Adds a batch. A history that cannot be read is kept beside the new one, never written over.
    func save(_ record: LuskoRenamerRecord) throws {
        let batches: [LuskoRenamerRecord]
        do {
            batches = try all()
        } catch {
            guard LuskoBackupData.setAside([fileURL]) else { throw error }
            batches = []
        }
        try write(Array((batches + [record]).suffix(Self.limit)))
    }

    /// Drops this batch, once it has been undone. A batch that was never stored leaves the others alone.
    func remove(_ record: LuskoRenamerRecord) throws {
        var batches = try all()
        // The stored date is kept to the second, so the moves are what identify a batch.
        guard let index = batches.lastIndex(where: {
            $0.levels == record.levels && abs($0.date.timeIntervalSince(record.date)) < 1
        }) else { return }
        batches.remove(at: index)
        if batches.isEmpty { clear() } else { try write(batches) }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Empty only when there is no file. Throws when there is one and it cannot be read.
    private func all() throws -> [LuskoRenamerRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let batches = try? decoder.decode([LuskoRenamerRecord].self, from: data) { return batches }
        // Earlier builds wrote one batch on its own.
        return [try decoder.decode(LuskoRenamerRecord.self, from: data)]
    }

    private func write(_ batches: [LuskoRenamerRecord]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(batches).write(to: fileURL, options: .atomic)
    }
}

enum LuskoRenamerStrings {
    static let title = "Renamer"
    static let summary = "Renames many files and folders at once: find and replace, add text, numbering, case and dates, with a preview before anything changes and undo, batch by batch."

    static let openWindow = "Open Renamer"
    static var settingsNote: String { LuskoToolWords.text("Renamer keeps extensions unless you turn on \"Include the extension\" in the window. Nothing changes on disk until you press Rename, and each batch can be undone, newest first.") }

    static var addFiles: String { LuskoToolWords.text("Add Files...") }
    static var addFolderContents: String { LuskoToolWords.text("Add Folder Contents...") }
    static var addFinderSelection: String { LuskoToolWords.text("Finder Selection") }
    static var clear: String { LuskoToolWords.text("Clear") }
    static var remove: String { LuskoToolWords.text("Remove") }
    static var rename: String { LuskoToolWords.text("Rename") }
    static var undoLast: String { LuskoToolWords.text("Undo Last Rename") }
    static var dropHint: String { LuskoToolWords.text("Drop files and folders here") }
    static var dropHintDetail: String { LuskoToolWords.text("Or use Add Files, Add Folder Contents or Finder Selection.") }
    static var pickerMessage: String { LuskoToolWords.text("Choose files and folders to rename") }
    static var folderPickerMessage: String { LuskoToolWords.text("Choose a folder whose contents you want to rename") }
    static var finderNothing: String { LuskoToolWords.text("Nothing is selected in Finder.") }
    static var finderFailed: String { LuskoToolWords.text("Finder did not answer. Allow Lusko to control Finder in System Settings > Privacy & Security > Automation.") }

    static var colOriginal: String { LuskoToolWords.text("Original name") }
    static var colNew: String { LuskoToolWords.text("New name") }
    static var unchangedName: String { LuskoToolWords.text("No change") }

    static var secFind: String { LuskoToolWords.text("Find and replace") }
    static var findField: String { LuskoToolWords.text("Find") }
    static var replaceField: String { LuskoToolWords.text("Replace with") }
    static var regexToggle: String { LuskoToolWords.text("Regular expression") }
    static var matchCaseToggle: String { LuskoToolWords.text("Match case") }
    static var secCase: String { LuskoToolWords.text("Change case") }
    static var secAdd: String { LuskoToolWords.text("Add text") }
    static var prefixField: String { LuskoToolWords.text("Before the name") }
    static var suffixField: String { LuskoToolWords.text("After the name") }
    static var secNumber: String { LuskoToolWords.text("Numbering") }
    static var numberStart: String { LuskoToolWords.text("Start at") }
    static var numberStep: String { LuskoToolWords.text("Step") }
    static var numberPadding: String { LuskoToolWords.text("Digits") }
    static var numberNote: String { LuskoToolWords.text("Numbered in the order of the list.") }
    static var secDate: String { LuskoToolWords.text("Date") }
    static var dateFormat: String { LuskoToolWords.text("Format") }
    static var separator: String { LuskoToolWords.text("Separator") }
    static var secOptions: String { LuskoToolWords.text("Extensions") }
    static var includeExtension: String { LuskoToolWords.text("Include the extension") }
    static var includeExtensionNote: String { LuskoToolWords.text("Off: extensions are kept exactly as they are, and folders are renamed whole.") }

    static func caseTitle(_ mode: LuskoRenamerCase) -> String {
        switch mode {
        case .unchanged: return LuskoToolWords.text("Unchanged")
        case .lower: return LuskoToolWords.text("lowercase")
        case .upper: return LuskoToolWords.text("UPPERCASE")
        case .title: return LuskoToolWords.text("Title Case")
        }
    }

    static func positionTitle(_ position: LuskoRenamerPosition) -> String {
        LuskoToolWords.text(position == .before ? "Before the name" : "After the name")
    }

    static func dateSourceTitle(_ source: LuskoRenamerDateSource) -> String {
        switch source {
        case .created: return LuskoToolWords.text("Created")
        case .modified: return LuskoToolWords.text("Modified")
        case .today: return LuskoToolWords.text("Today")
        }
    }

    static func summaryLine(changed: Int, problems: Int, total: Int) -> String {
        if total == 0 { return LuskoToolWords.text("No items yet") }
        var text = changed == 1 ? LuskoToolWords.text("1 item will be renamed") : String(format: LuskoToolWords.text("%d items will be renamed"), changed)
        if problems > 0 { text += String(format: LuskoToolWords.text(", %d with a problem"), problems) }
        return text
    }

    static func renamed(_ count: Int) -> String { count == 1 ? LuskoToolWords.text("Renamed 1 item.") : String(format: LuskoToolWords.text("Renamed %d items."), count) }
    static func undone(_ count: Int) -> String { count == 1 ? LuskoToolWords.text("Restored 1 name.") : String(format: LuskoToolWords.text("Restored %d names."), count) }
    static func undoNotKept(_ reason: String) -> String {
        String(format: LuskoToolWords.text("The undo history could not be saved, so this will not survive a restart. %@"), reason)
    }
    static func undoAvailable(_ count: Int) -> String {
        count == 1 ? LuskoToolWords.text("Undo the last rename (1 item)") : String(format: LuskoToolWords.text("Undo the last rename (%d items)"), count)
    }
    static func badPattern(_ message: String) -> String { String(format: LuskoToolWords.text("The find pattern is not valid: %@"), message) }
}
