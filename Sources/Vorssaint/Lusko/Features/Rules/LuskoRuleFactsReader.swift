// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M2. Reads the disk into `LuskoRuleFacts`. READ-ONLY: this file never writes,
// moves or deletes anything. Foundation and CoreServices only, so it is test-linked and the
// tests run it against real scratch files.
//
// Source URL: `kMDItemWhereFroms` first, then the quarantine record's data/origin URLs. The
// quarantine record is the same one Messaging downloads reads for the agent name. Lusko's
// Downloader does not stamp either (the plan's M-Q4 is answered "no, not in this pass").

import CoreServices
import Darwin
import Foundation

enum LuskoRuleFactsReader {
    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentTypeKey, .addedToDirectoryDateKey,
        .creationDateKey, .contentModificationDateKey, .fileSizeKey, .tagNamesKey, .labelNumberKey,
        .quarantinePropertiesKey, .volumeUUIDStringKey,
    ]

    /// Facts for one item, or nil if it is gone, unreadable, or a symbolic link (links are
    /// never acted on: moving or trashing one would be a decision about what it points at).
    static func facts(for url: URL, depth: Int = 0) -> LuskoRuleFacts? {
        let standardized = url.standardizedFileURL
        guard let values = try? standardized.resourceValues(forKeys: Set(resourceKeys)) else { return nil }
        if values.isSymbolicLink == true { return nil }
        var facts = LuskoRuleFacts(path: standardized.path)
        let isPackage = values.isPackage ?? false
        facts.isPackage = isPackage
        facts.isFolder = (values.isDirectory ?? false) && !isPackage
        facts.contentType = values.contentType?.identifier
        facts.dateCreated = values.creationDate
        facts.dateAdded = values.addedToDirectoryDate ?? values.creationDate
        facts.dateModified = values.contentModificationDate
        facts.dateLastOpened = lastOpened(standardized)
        facts.size = Int64(values.fileSize ?? 0)
        facts.tags = values.tagNames ?? []
        facts.colorLabel = values.labelNumber ?? 0
        facts.depth = depth

        var sources = whereFroms(standardized)
        if let quarantine = values.quarantineProperties {
            for text in quarantineURLs(quarantine) where !sources.contains(text) { sources.append(text) }
            facts.quarantineAgentName = quarantine["LSQuarantineAgentName"] as? String
            facts.quarantineAgentBundleID = quarantine["LSQuarantineAgentBundleIdentifier"] as? String
        }
        facts.sourceURLs = sources
        facts.fileKey = fileKey(standardized, volumeUUID: values.volumeUUIDString)
        return facts
    }

    /// Items directly in `root`, plus `depth` further levels of subfolders. Hidden items,
    /// symbolic links and the inside of packages are skipped. Folders are returned as items
    /// themselves AND descended into when depth allows.
    static func candidates(in root: URL, depth: Int, fileManager: FileManager = .default) -> [(url: URL, depth: Int)] {
        var found: [(URL, Int)] = []
        func walk(_ dir: URL, level: Int) {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]) else { return }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let v = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                if v?.isSymbolicLink == true { continue }
                found.append((entry, level))
                if v?.isDirectory == true, v?.isPackage != true, level < depth {
                    walk(entry, level: level + 1)
                }
            }
        }
        walk(root, level: 0)
        return found
    }

    // MARK: - Pieces

    static func whereFroms(_ url: URL) -> [String] {
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = getxattr(url.path, name, &buffer, size, 0, XATTR_NOFOLLOW)
        guard read > 0,
              let plist = try? PropertyListSerialization.propertyList(from: Data(buffer.prefix(read)), format: nil),
              let list = plist as? [Any] else { return [] }
        return list.compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    static func lastOpened(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let value = MDItemCopyAttribute(item, kMDItemLastUsedDate) else { return nil }
        return value as? Date
    }

    /// Volume UUID + inode: stable across moves and renames on one volume, which is what the
    /// ledger and the journal need ("is this still the same file?").
    static func fileKey(_ url: URL, volumeUUID: String?) -> String {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return "" }
        return "\(volumeUUID ?? "dev\(st.st_dev)"):\(st.st_ino)"
    }

    /// The data URL then the origin URL of a quarantine record, as text. (LaunchServices only
    /// fills these when the downloading app recorded them; setting them through
    /// `URLResourceValues` is silently dropped, so tests exercise this with a literal dictionary.)
    static func quarantineURLs(_ quarantine: [String: Any]) -> [String] {
        ["LSQuarantineDataURL", "LSQuarantineOriginURL"].compactMap { urlText(quarantine[$0]) }
    }

    private static func urlText(_ value: Any?) -> String? {
        if let url = value as? URL { return url.absoluteString }
        if let text = value as? String, !text.isEmpty { return text }
        return nil
    }
}
