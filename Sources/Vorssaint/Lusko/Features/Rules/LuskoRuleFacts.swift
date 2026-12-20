// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M1. Everything a condition can read about one file, as a plain value.
// PURE, TEST-LINKED. The live reader (`LuskoRuleFactsReader`) fills it from the disk;
// every test builds it by hand, so the evaluator and planner never touch a file.

import Foundation

struct LuskoRuleFacts: Equatable, Sendable {
    /// Absolute, standardized.
    var path: String
    var isFolder: Bool = false
    var isPackage: Bool = false
    /// Uniform Type Identifier, e.g. "public.jpeg".
    var contentType: String?
    var dateAdded: Date?
    var dateCreated: Date?
    var dateModified: Date?
    var dateLastOpened: Date?
    var size: Int64 = 0
    var tags: [String] = []
    /// Finder label number, 0 = none (see `LuskoRuleLabels`).
    var colorLabel: Int = 0
    /// Where the file came from, most specific first: `kMDItemWhereFroms`, then the
    /// quarantine record's data URL and origin URL.
    var sourceURLs: [String] = []
    /// Quarantine agent name ("Safari", "WhatsApp", ...), the field Messaging downloads reads.
    var quarantineAgentName: String?
    var quarantineAgentBundleID: String?
    /// Levels below the watched folder: 0 = a direct child.
    var depth: Int = 0
    /// Volume UUID + file resource identifier. Survives moves and renames on a volume.
    var fileKey: String = ""

    init(path: String) { self.path = path }

    var fullName: String { (path as NSString).lastPathComponent }
    var parentPath: String { (path as NSString).deletingLastPathComponent }

    /// Name without the extension. A dotfile like ".zshrc" has no extension.
    var name: String { Self.split(fullName).name }
    var fileExtension: String { Self.split(fullName).ext }

    static func split(_ fullName: String) -> (name: String, ext: String) {
        let ns = fullName as NSString
        let ext = ns.pathExtension
        if ext.isEmpty { return (fullName, "") }
        return (ns.deletingPathExtension, ext)
    }

    /// Host of the first source URL that has one, lowercased.
    var sourceHost: String? {
        for text in sourceURLs {
            if let host = URL(string: text)?.host?.lowercased(), !host.isEmpty { return host }
        }
        return nil
    }

    /// Changes when the file's identity as the user sees it changes: name, size, mtime.
    /// The ledger stores this, so a file that is edited re-qualifies and one that is
    /// merely re-scanned does not.
    var factsHash: String {
        Self.factsHash(fullName: fullName, size: size, modified: dateModified)
    }

    static func factsHash(fullName: String, size: Int64, modified: Date?) -> String {
        "\(fullName)|\(size)|\(modified.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "-")"
    }
}
