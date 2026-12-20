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
