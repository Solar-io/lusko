// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M4. The refusals: folders a rule may never watch or write into, files that are
// not finished arriving, and files another Lusko feature owns. PURE.
//
// These are deliberately blunt. A rule set pointed at a system folder is refused as a whole and
// reported by `--config-validate`; there is no override switch.

import Foundation

/// What the watcher saw of a file on its previous look.
struct LuskoRuleObservation: Equatable, Sendable {
    var size: Int64
    var modified: Date?

    init(size: Int64, modified: Date?) { self.size = size; self.modified = modified }
    init(_ facts: LuskoRuleFacts) { size = facts.size; modified = facts.dateModified }
}

enum LuskoRuleSafety {
    /// A file younger than this (by modification time) is probably still being written.
    static let settleSeconds: TimeInterval = 2

    private static let incompleteExtensions: Set<String> = ["download", "part", "partial", "crdownload", "tmp"]

    static let stillChangingReason = "still changing"
    static let unfinishedDownloadReason = "unfinished download; waiting for it to be renamed"

    static func isIncomplete(fullName: String) -> Bool {
        incompleteExtensions.contains((fullName as NSString).pathExtension.lowercased())
    }

    /// True when it is safe to act on the file now.
    /// `previous` nil means "no earlier observation is required" (a manual run or a preview);
    /// otherwise size and modification time must equal what was seen on the last look.
    static func isSettled(_ facts: LuskoRuleFacts, previous: LuskoRuleObservation?, requiresObservation: Bool, now: Date) -> Bool {
        if isIncomplete(fullName: facts.fullName) { return false }
        if let modified = facts.dateModified, now.timeIntervalSince(modified) < settleSeconds { return false }
        if requiresObservation {
            guard let previous else { return false }
            return previous == LuskoRuleObservation(facts)
        }
        return true
    }

    // MARK: - Items that are themselves protected

    private static let protectedHomeItems = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
                                             "Applications", "Sites"]

    /// True for one of the person's standard home folders (Desktop, Documents, Downloads...), except Library.
    /// Those may be SCANNED (their contents read) but are never themselves renamed or moved.
    static func isStandardHomeFolder(path rawPath: String, home: String = NSHomeDirectory()) -> Bool {
        let path = LuskoRulePaths.expand(rawPath, home: home)
        let homePath = LuskoRulePaths.expand("~", home: home)
        return protectedHomeItems.contains { $0 != "Library" && path == homePath + "/" + $0 }
    }

    /// Why this ITEM (not the folder being watched) must never be acted on, or nil. Watching your home folder
    /// is allowed; trashing or moving ~/Documents because a rule said "folders" is not.
    static func protectedItemReason(path rawPath: String, isFolder: Bool, home: String = NSHomeDirectory(),
                                    appSupport: String? = nil) -> String? {
        // `isFolder` is a plain folder: a package (.app, .photoslibrary) is one file to the user and may be moved.
        guard isFolder else { return nil }
        let path = LuskoRulePaths.expand(rawPath, home: home)
        let homePath = LuskoRulePaths.expand("~", home: home)
        for name in protectedHomeItems where path == homePath + "/" + name {
            return "~/\(name) is one of your standard folders"
        }
        if let why = refusedReason(forFolder: path, home: home, appSupport: appSupport) { return why }
        return nil
    }

    // MARK: - Folders

    private static let refusedTrees = ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/etc", "/private/etc", "/dev", "/cores"]
    private static let refusedExactly = ["/", "/Users", "/Volumes", "/private", "/private/var", "/var", "/tmp", "/private/tmp"]
    private static let packageSuffixes = [".app", ".framework", ".bundle", ".plugin", ".xpc", ".photoslibrary", ".musiclibrary",
                                          ".tvlibrary", ".fcpbundle", ".logicx", ".appex", ".kext", ".prefPane"]

    /// Why a rule set must not watch (or an action must not write into) this folder, or nil.
    /// `depth` is the set's subfolder depth; `appSupport` is Lusko's own Application Support folder.
    static func refusedReason(forFolder rawPath: String, depth: Int = 0, home: String = NSHomeDirectory(),
                              appSupport: String? = nil) -> String? {
        let path = LuskoRulePaths.expand(rawPath, home: home)
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let homePath = LuskoRulePaths.expand("~", home: home)
        let variants = Set([path, resolved])
        func within(_ root: String, _ candidate: String) -> Bool { candidate == root || candidate.hasPrefix(root + "/") }

        for candidate in variants {
            if refusedExactly.contains(candidate) { return "\"\(rawPath)\" is a system location" }
            for tree in refusedTrees where within(tree, candidate) { return "\"\(rawPath)\" is inside \(tree), a system location" }
            if candidate == homePath, depth > 0 {
                return "your whole home folder cannot be scanned into subfolders (depth must be 0)"
            }
            if candidate == (homePath as NSString).deletingLastPathComponent { return "\"\(rawPath)\" is the Users folder" }
            let library = homePath + "/Library"
            // iCloud Drive lives in Mobile Documents; OneDrive, Google Drive, Dropbox and Box live in CloudStorage.
            if within(library, candidate), !within(library + "/Mobile Documents", candidate), !within(library + "/CloudStorage", candidate) {
                return "\"\(rawPath)\" is inside your Library folder (only cloud drives in Library/Mobile Documents and Library/CloudStorage are allowed)"
            }
            for hidden in ["/.Trash", "/.ssh", "/.gnupg"] where within(homePath + hidden, candidate) {
                return "\"\(rawPath)\" is inside ~\(hidden)"
            }
            if let appSupport, within(LuskoRulePaths.expand(appSupport, home: home), candidate) {
                return "\"\(rawPath)\" is Lusko's own data folder"
            }
            if URL(fileURLWithPath: candidate).pathComponents.contains(where: { part in
                packageSuffixes.contains { part.lowercased().hasSuffix($0.lowercased()) } }) {
                return "\"\(rawPath)\" is inside an app or package"
            }
        }
        return nil
    }
}
