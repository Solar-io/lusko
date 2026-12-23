// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The delete guard: where a share lives in the cloud, and which of the things found there Lusko may delete.
// PURE and TEST-LINKED.
//
// THE RULE. Lusko deletes only a file it recorded, found at its recorded path in its own share folder, and still
// the one it uploaded: the same cloud id where there is one, and the same size, and the same hash or time.
// Anything else stays where it is.

import Foundation

enum LuskoSharePath {
    static let rootFolder = "Lusko Shared"
    /// The providers that can share. S3 is signed links, at most 7 days, files only.
    static let providers: [LuskoCloudProviderKind] = [.drive, .onedrive, .dropbox, .s3]
    static let s3MaxLink: TimeInterval = 7 * 86_400

    static func isToken(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func isBucket(_ text: String) -> Bool {
        text.range(of: #"^[a-z0-9][a-z0-9._-]{1,62}$"#, options: .regularExpression) != nil && !text.contains("..")
    }

    static func isCode(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9]{1,32}$"#, options: .regularExpression) != nil
    }

    static func isRelative(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 2000,
              !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// The rclone remote of an account, with the options sharing depends on. Drive must delete for good: a
    /// trashed file can stay reachable by its link.
    static func fs(account: LuskoCloudAccount) -> String {
        switch account.type {
        case .drive:
            return account.remote + ",use_trash=false,trashed_only=false,shared_with_me=false,"
                + "skip_gdocs=false,skip_shortcuts=false,skip_dangling_shortcuts=false:"
        case .s3:
            return account.remote + ",no_check_bucket=true,directory_markers=false:"
        default:
            return account.remote + ":"
        }
    }

    /// The same remote for removing a share's EMPTY folder. On Drive the folder goes to the trash instead: if someone
    /// added a file to it in the last moment, that file can still be put back.
    static func folderFs(account: LuskoCloudAccount) -> String {
        fs(account: account).replacingOccurrences(of: "use_trash=false", with: "use_trash=true")
    }

    /// The share's own folder. nil for anything that is not a well-formed token (and bucket).
    static func folder(token: String, bucket: String?) -> String? {
        guard isToken(token) else { return nil }
        let base = rootFolder + "/" + token
        guard let bucket else { return base }
        return isBucket(bucket) ? bucket + "/" + base : nil
    }
}

/// One thing found in a share folder.
struct LuskoShareEntry: Equatable, Sendable {
    /// Relative to the share folder.
    var path: String
    var isDirectory: Bool
    var size: Int64
    var modified: Double?
    var id: String?
    var hashes: [String: String]
}

enum LuskoShareGuard {
    enum Verdict: Equatable {
        case delete
        /// Nothing at that path.
        case missing
        /// Something is there that is not, or not provably, what was uploaded.
        case keep
    }

    static func verdict(_ file: LuskoShareFile, in entries: [LuskoShareEntry]) -> Verdict {
        let found = entries.filter { $0.path == file.path }
        if found.isEmpty { return .missing }
        // Two things with one name (Drive allows that): a delete by path could take the wrong one.
        guard found.count == 1, let entry = found.first, !entry.isDirectory else { return .keep }
        if let id = file.remoteID, entry.id != id { return .keep }
        guard entry.size == (file.remoteSize ?? file.size) else { return .keep }
        let shared = Set(file.hashes?.keys.map { $0 } ?? []).intersection(entry.hashes.keys)
        if !shared.isEmpty {
            return shared.allSatisfy { file.hashes?[$0] == entry.hashes[$0] } ? .delete : .keep
        }
        if file.remoteID != nil { return .delete }
        guard let modified = entry.modified, abs(modified - file.modified) <= 2 else { return .keep }
        return .delete
    }

    /// The folders inside the share folder that Lusko's own files made, deepest first.
    static func ownSubfolders(_ files: [LuskoShareFile]) -> [String] {
        var folders: Set<String> = []
        for file in files {
            var parts = file.path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                folders.insert(parts.joined(separator: "/"))
                parts = parts.dropLast()
            }
        }
        return folders.sorted { ($0.components(separatedBy: "/").count, $1) > ($1.components(separatedBy: "/").count, $0) }
    }
}
