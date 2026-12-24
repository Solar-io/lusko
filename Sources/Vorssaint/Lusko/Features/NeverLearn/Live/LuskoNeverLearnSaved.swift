// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the "Never learn from these apps" settings page needs from the running app. APP-ONLY. The list itself, its add and remove and its
// change notification are `LuskoNeverLearn`'s.

import AppKit

@MainActor
enum LuskoNeverLearnSaved {
    /// Bundle ids of the password managers on this Mac, shown locked. The scan walks the disk, so keep it off a view's body.
    nonisolated static func installedPasswordManagers() -> [String] {
        LuskoNeverLearn.installedPasswordManagers(
            scanned: InstalledApps.installedApplications(includeSystemApplications: true).compactMap(\.bundleID),
            isInstalled: { InstalledApps.url(for: $0) != nil })
    }

    /// How many saved items the covered apps have: clipboard history, the Organizer and Recent Captures, pinned ones included.
    static func count(completion: @escaping (Int) -> Void) {
        let history = ClipboardHistoryService.shared.entries.map { (id: $0.id.uuidString, source: $0.sourceBundleID) }
        let captures = RecentCaptureService.shared.entries.map(\.sourceBundleID)
        withOrganizer({ store in (try? store.itemsFromNeverLearnApps().map(\.key)) ?? [] }) { organizer in
            completion(LuskoNeverLearn.savedItemCount(history: history, organizer: organizer ?? [], captures: captures))
        }
    }

    /// Deletes all of them. `completion` runs on the main thread once the Organizer's rows are gone.
    static func delete(completion: @escaping () -> Void) {
        // The Organizer first: it keeps an item that sits in a collection when the history alone lets it go.
        withOrganizer({ store in _ = try? store.deleteNeverLearnItems() }) { _ in
            let history = ClipboardHistoryService.shared
            history.entries.filter { LuskoNeverLearn.covers($0.sourceBundleID) }.forEach(history.remove)
            let captures = RecentCaptureService.shared
            captures.entries.filter { LuskoNeverLearn.covers($0.sourceBundleID) }.forEach(captures.remove)
            completion()
        }
    }

    /// The open store, or the database on disk while the Organizer is off; nil when there is none. Never on the main thread.
    private static func withOrganizer<T: Sendable>(_ work: @escaping @Sendable (LuskoClipStore) -> T, then: @escaping (T?) -> Void) {
        let open = LuskoClipService.shared.engine?.store
        let exists = LuskoClipBridge.databaseExists()
        DispatchQueue.global(qos: .userInitiated).async {
            let store = open ?? (exists ? try? LuskoClipStore(directory: LuskoClipPaths.live.directory) : nil)
            let result = store.map(work)
            DispatchQueue.main.async { then(result) }
        }
    }
}
