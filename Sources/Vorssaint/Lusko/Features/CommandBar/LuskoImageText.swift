// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Text in images: what of the recognised text may be kept, which image is read next, and putting the text on the item it came
// from, so deleting the item deletes the text. TEST-LINKED.

import Foundation

enum LuskoImageText {
    static let maxCharacters = 4_000

    /// What of the recognised lines may be stored. A line the clipboard history would refuse to keep is dropped. A one-time code
    /// setup link drops the whole picture: a long one wraps, and the lines after the first still carry its secret.
    static func kept(_ lines: [String], filterSensitive: Bool) -> String {
        let unbroken = lines.joined().filter { !$0.isWhitespace }.lowercased()
        if unbroken.contains("otpauth:") || unbroken.contains("otpauth-migration:") { return "" }
        let text = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && ClipboardHistoryCapturePolicy.keepsText($0, filterSensitive: filterSensitive) }
            .joined(separator: "\n")
        return String(text.prefix(maxCharacters))
    }

    /// The newest history image not read yet. `ignored` says which apps are left out, as the lists stand now.
    static func nextClip(_ entries: [ClipboardHistoryEntry], ignored: (String) -> Bool, blockedHashes: Set<String>,
                         skipping: Set<UUID>) -> ClipboardHistoryEntry? {
        entries.filter {
            $0.kind == .image && $0.imageText == nil && $0.imageFile != nil && !skipping.contains($0.id)
                && !($0.sourceBundleID.map(ignored) ?? false)
                && !($0.imageHash.map(blockedHashes.contains) ?? false)
        }.max { $0.copiedAt < $1.copiedAt }
    }

    /// The newest recent screenshot not read yet. One whose app in front is not known is read only while no app is ignored.
    static func nextCapture(_ captures: [RecentCaptureEntry], ignored: (String) -> Bool, readsUnnamed: Bool,
                            skipping: Set<UUID>) -> RecentCaptureEntry? {
        captures.filter {
            guard $0.kind == .screenshot, $0.imageText == nil, !skipping.contains($0.id) else { return false }
            guard let source = $0.sourceBundleID, !source.isEmpty else { return readsUnnamed }
            return !ignored(source)
        }.max { $0.createdAt < $1.createdAt }
    }

    /// The image hashes of screenshots of ignored apps, so a later copy of one is not read either.
    static func blockedHashes(_ captures: [RecentCaptureEntry], ignored: (String) -> Bool) -> Set<String> {
        Set(captures.filter { $0.sourceBundleID.map(ignored) ?? false }.map { hex($0.screenshotDigest) }
            .filter { !$0.isEmpty })
    }

    /// The history's spelling of an image hash.
    static func hex(_ digest: Data?) -> String {
        (digest ?? Data()).map { String(format: "%02x", $0) }.joined()
    }

    /// False, changing nothing, when the item has gone or now holds another picture.
    static func apply(_ text: String, to entries: inout [ClipboardHistoryEntry], id: UUID, hash: String?) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id && $0.kind == .image && $0.imageHash == hash }) else { return false }
        entries[index].imageText = text
        return true
    }
}
