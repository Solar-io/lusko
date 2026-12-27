// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The rules for the two data files a settings export carries beyond configuration:
// the clipboard history and the scratchpad. Both are JSON in Application Support.
// Foundation only apart from the clipboard model, which the test binary compiles.

import Foundation

enum LuskoBackupData {
    /// The clipboard history as a backup carries it: text entries only, and never one that
    /// looks like a secret. Images and files stay on the Mac that copied them; their
    /// pictures and paths mean nothing elsewhere. nil when the data is not a history.
    static func portableClipboardHistory(_ data: Data) -> Data? {
        guard let entries = decodeHistory(data) else { return nil }
        let kept = entries.filter { $0.kind == .text && !carriesSecret($0.text) }
        return ClipboardHistoryEditing.encodedHistory(kept)?.data
    }

    /// Stricter than the live capture filter, because a backup file is plain text on disk.
    /// `ClipboardHistorySensitiveText.looksSensitive` returns early for web addresses, so a
    /// copied `https://user:pass@host/x` passes it. Here any `scheme://userinfo@` anywhere in
    /// the text counts (a username, a password, or both), on top of the generic secret shapes.
    /// Fails closed if the pattern cannot be compiled.
    static func carriesSecret(_ text: String) -> Bool {
        if ClipboardHistorySensitiveText.looksSensitive(text) { return true }
        guard let userinfo = urlUserinfo else { return true }
        return userinfo.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static let urlUserinfo = try? NSRegularExpression(
        pattern: #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s/?#@]+@"#)

    /// Renames files Lusko could not read, so the next save cannot replace or sweep them away.
    /// False when one of them could not be moved; the caller must then not write over it.
    static func setAside(_ urls: [URL], now: Date = Date(), fileManager: FileManager = .default) -> Bool {
        let stamp = Int(now.timeIntervalSince1970)
        var moved = true
        for url in urls where fileManager.fileExists(atPath: url.path) {
            let kept = url.deletingLastPathComponent()
                .appendingPathComponent("unreadable-\(stamp)-\(url.lastPathComponent)")
            let done = (try? fileManager.moveItem(at: url, to: kept)) != nil
            moved = done && moved
            // Only the newest copy of each is kept; older ones would pile up out of reach of Clear.
            guard done else { continue }
            removeAside(named: url.lastPathComponent, in: url.deletingLastPathComponent(), keeping: kept,
                        fileManager: fileManager)
        }
        return moved
    }

    /// Deletes set-aside copies of the file called `name`: all of them, or only those set aside before `cutoff`.
    static func removeAside(named name: String, in folder: URL, olderThan cutoff: Date? = nil, keeping: URL? = nil,
                            fileManager: FileManager = .default) {
        for found in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let parts = found.split(separator: "-", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == "unreadable", parts[2] == name, found != keeping?.lastPathComponent,
                  let stamp = TimeInterval(parts[1]),
                  cutoff.map({ stamp < $0.timeIntervalSince1970 }) ?? true else { continue }
            try? fileManager.removeItem(at: folder.appendingPathComponent(found))
        }
    }

    static let collectionsPath = "clipboard-organizer/collections.json"
    static let pendingCollectionsPath = "clipboard-organizer/collections-restore.json"

    /// Clipboard collections as a backup carries them: every collection, with its text items only and never one
    /// that looks like a secret. nil when the data is not a collections file.
    static func portableCollections(_ data: Data) -> Data? {
        guard var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let collections = file["collections"] as? [[String: Any]] else { return nil }
        file["collections"] = collections.map { collection -> [String: Any] in
            var collection = collection
            collection["items"] = (collection["items"] as? [[String: Any]] ?? []).filter { item in
                guard let text = item["text"] as? String, (item["filePaths"] as? [Any] ?? []).isEmpty,
                      item["imageName"] == nil else { return false }
                return !carriesSecret(text) && !carriesSecret(item["title"] as? String ?? "")
            }
            return collection
        }
        return try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    /// Restoring a clipboard history keeps this Mac's image and file entries. A backup never
    /// carries them, and replacing the file would leave their pictures unreferenced, which the
    /// next launch sweeps away. Anything unreadable falls back to the restored data.
    static func restoredClipboardHistory(restored: Data, local: Data?) -> Data {
        guard let entries = decodeHistory(restored) else { return restored }
        let localKept = local.flatMap(decodeHistory)?.filter { $0.kind != .text } ?? []
        guard !localKept.isEmpty else { return restored }
        return ClipboardHistoryEditing.encodedHistory(entries + localKept)?.data ?? restored
    }

    private static func decodeHistory(_ data: Data) -> [ClipboardHistoryEntry]? {
        try? JSONDecoder().decode([ClipboardHistoryEntry].self, from: data)
    }
}
