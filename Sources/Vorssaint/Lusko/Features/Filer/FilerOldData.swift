// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What the old Organizer left on disk that holds text read out of a person's files (docs/lusko/WPN-FILER-REBUILD.md Slice 12): its search index
// (`organizer/index`) and its extraction cache (`organizer/cache`). Filer never reads either. This removes them once Slice 12 is installed, at every
// launch until they are gone, and touches nothing else: config.json, the Organizer ledger and journal, and Filer's own folder are left as they are.
// PURE and TEST-LINKED: Foundation only, the file manager is a parameter.
//
// A folder that is a link is removed as the link and never followed, so the cleanup cannot reach into a place the link points at.

import Foundation

enum FilerOldData {
    /// The folders removed, under the app's Application Support folder, as names below `organizer/`.
    static let folderNames = ["index", "cache"]

    /// Removes the old index and cache folders. Returns the names removed. A name that is not there is skipped; one that cannot be removed is skipped and
    /// tried again at the next launch.
    @discardableResult
    static func clear(container: URL, fileManager: FileManager = .default) -> [String] {
        let organizer = container.appendingPathComponent("organizer", isDirectory: true)
        var removed: [String] = []
        for name in folderNames {
            let url = organizer.appendingPathComponent(name, isDirectory: true)
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            if (try? fileManager.removeItem(at: url)) != nil { removed.append(name) }
        }
        return removed
    }
}
