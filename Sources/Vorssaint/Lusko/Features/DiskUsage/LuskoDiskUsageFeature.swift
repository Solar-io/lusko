// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage: pick a folder or volume, scan it, and see where the space went as a ring chart, a treemap or columns,
// with a sortable table beside the chart. The descriptor and the strings.
//
// Ships ON by default: it needs no permission of its own and reads nothing until you pick a folder and press Scan.
// `settingsPageID` is a CLAIM made good by `Surface/LuskoDiskUsageSurface.swift`; the window is the module's
// `LuskoAppSurface`. The scan, the tree and the layout are ported from Nolvi's Disk Usage tool (solar.io,
// Apache-2.0); see the headers of the other files in this folder.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob): Foundation only. `Live/` and `Surface/` are app-only.

import Foundation

enum LuskoDiskUsageFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "diskUsage",
        group: .tools,
        symbolName: "chart.pie",
        title: LuskoDiskUsageStrings.title,
        summary: LuskoDiskUsageStrings.summary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: true,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "diskUsage",
        panelSectionID: nil,
        isInstanced: false)
}

enum LuskoDiskUsageStrings {
    static let title = "Disk Usage"
    static let summary = "Shows where the space on a folder or disk went: scan it, then browse the biggest folders and files as a ring chart, a treemap or columns, reveal them in Finder or move them to the Trash."

    static let openWindow = "Open Disk Usage"
    static var settingsNote: String { LuskoToolWords.text("Disk Usage only reads file sizes. Scanning Home leaves out Desktop, Documents, Downloads and other protected folders so macOS does not ask for access; scan one of them directly to include it. Moving an item to the Trash always asks first and can be undone from the Trash.") }

    static let chooseFolder = "Choose Folder..."
    static let pickerMessage = "Choose a folder or disk to scan"
    static let pickerPrompt = "Scan"
    static let home = "Home Folder"
    static let volumes = "Volumes"
    static let dataVolume = "User data volume"
    static let rescan = "Rescan"
    static let stop = "Stop"
    static let back = "Back"
    static let forward = "Forward"
    static let enclosing = "Enclosing Folder"
    static let viewRing = "Ring"
    static let viewTreemap = "Treemap"
    static let viewColumns = "Columns"
    static let colName = "Name"
    static let colSize = "Size"
    static let colFiles = "Files"
    static let colShare = "Share"
    static let emptyTitle = "Choose a folder or disk to scan"
    static let emptyDetail = "Pick one above. The chart fills in while the scan runs, and you can stop it at any time."
    static let nothingHere = "Nothing to show in this folder."

    static let open = "Open"
    static let reveal = "Reveal in Finder"
    static let copyPath = "Copy Path"
    static let moveToTrash = "Move to Trash..."
    static let scanThis = "Scan This Folder"
    static let cancel = "Cancel"
    static let trashButton = "Move to Trash"

    static func trashTitle(_ name: String) -> String { "Move “\(name)” to the Trash?" }
    static func trashDetail(isFolder: Bool, size: String) -> String {
        "\(isFolder ? "The folder and everything in it" : "The file") (\(size)) goes to the Trash. You can put it back from there."
    }
    static func trashed(_ name: String) -> String { "Moved “\(name)” to the Trash." }
    static func refusal(_ refusal: LuskoDUTrash.Refusal) -> String {
        switch refusal {
        case .notConfirmed: return "Move to Trash was not confirmed."
        case .notAnItem: return "That is a group of items, not a file or folder."
        case .isRoot: return "The scanned folder itself cannot be moved to the Trash from here."
        case .outsideRoot: return "That item is no longer inside the scanned folder, so it was left alone."
        case .missing: return "That item is already gone. Rescan to refresh."
        case .failed(let message): return "Could not move it to the Trash: \(message)"
        }
    }
    static func notAccessible(_ path: String) -> String { "Could not read \(path)." }
    static func itemCount(_ files: Int) -> String { files == 1 ? "1 file" : "\(LuskoDU.fmtCount(files)) files" }
}
