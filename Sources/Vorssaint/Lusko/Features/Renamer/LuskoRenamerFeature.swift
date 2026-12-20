// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer: batch rename files and folders with a live preview and a one-click undo of the last batch.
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

/// The last batch, kept on disk so Undo still works after the app restarts. One record: a new batch replaces it.
struct LuskoRenamerUndoStore {
    let fileURL: URL

    func load() -> LuskoRenamerRecord? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoRenamerRecord.self, from: data)
    }

    func save(_ record: LuskoRenamerRecord) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: fileURL, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

enum LuskoRenamerStrings {
    static let title = "Renamer"
    static let summary = "Renames many files and folders at once: find and replace, add text, numbering, case and dates, with a preview before anything changes and an undo for the last batch."

    static let openWindow = "Open Renamer"
    static let settingsNote = "Renamer keeps extensions unless you turn on \"Include the extension\" in the window. Nothing changes on disk until you press Rename, and the last batch can be undone."

    static let addFiles = "Add Files..."
    static let addFolderContents = "Add Folder Contents..."
    static let addFinderSelection = "Finder Selection"
    static let clear = "Clear"
    static let remove = "Remove"
    static let rename = "Rename"
    static let undoLast = "Undo Last Rename"
    static let dropHint = "Drop files and folders here"
    static let dropHintDetail = "Or use Add Files, Add Folder Contents or Finder Selection."
    static let pickerMessage = "Choose files and folders to rename"
    static let folderPickerMessage = "Choose a folder whose contents you want to rename"
    static let finderNothing = "Nothing is selected in Finder."
    static let finderFailed = "Finder did not answer. Allow Lusko to control Finder in System Settings > Privacy & Security > Automation."

    static let colOriginal = "Original name"
    static let colNew = "New name"
    static let unchangedName = "No change"

    static let secFind = "Find and replace"
    static let findField = "Find"
    static let replaceField = "Replace with"
    static let regexToggle = "Regular expression"
    static let matchCaseToggle = "Match case"
    static let secCase = "Change case"
    static let secAdd = "Add text"
    static let prefixField = "Before the name"
    static let suffixField = "After the name"
    static let secNumber = "Numbering"
    static let numberStart = "Start at"
    static let numberStep = "Step"
    static let numberPadding = "Digits"
    static let numberNote = "Numbered in the order of the list."
    static let secDate = "Date"
    static let dateFormat = "Format"
    static let separator = "Separator"
    static let secOptions = "Extensions"
    static let includeExtension = "Include the extension"
    static let includeExtensionNote = "Off: extensions are kept exactly as they are, and folders are renamed whole."

    static func caseTitle(_ mode: LuskoRenamerCase) -> String {
        switch mode {
        case .unchanged: return "Unchanged"
        case .lower: return "lowercase"
        case .upper: return "UPPERCASE"
        case .title: return "Title Case"
        }
    }

    static func positionTitle(_ position: LuskoRenamerPosition) -> String {
        position == .before ? "Before the name" : "After the name"
    }

    static func dateSourceTitle(_ source: LuskoRenamerDateSource) -> String {
        switch source {
        case .created: return "Created"
        case .modified: return "Modified"
        case .today: return "Today"
        }
    }

    static func summaryLine(changed: Int, problems: Int, total: Int) -> String {
        if total == 0 { return "No items yet" }
        var text = changed == 1 ? "1 item will be renamed" : "\(changed) items will be renamed"
        if problems > 0 { text += ", \(problems) with a problem" }
        return text
    }

    static func renamed(_ count: Int) -> String { count == 1 ? "Renamed 1 item." : "Renamed \(count) items." }
    static func undone(_ count: Int) -> String { count == 1 ? "Restored 1 name." : "Restored \(count) names." }
    static func undoAvailable(_ count: Int) -> String {
        count == 1 ? "Undo the last rename (1 item)" : "Undo the last rename (\(count) items)"
    }
    static func badPattern(_ message: String) -> String { "The find pattern is not valid: \(message)" }
}
