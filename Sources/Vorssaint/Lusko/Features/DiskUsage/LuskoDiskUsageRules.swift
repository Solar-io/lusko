// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Disk Usage inside Cleaner, what Cleaner's rules leave out of it. Only the exclusions count here: which folder to look
// through is the person's own choice on the screen. PURE and TEST-LINKED.

import Foundation

enum LuskoDURules {
    /// The question the scanner asks of every file and folder below `root`, or nil when nothing is excluded. Rules know real
    /// paths, so a root reached through a link is asked about by where it leads.
    static func leavesOut(_ rules: LuskoCleanerRuleSet, root: String) -> (@Sendable (String, Bool) -> Bool)? {
        guard rules.hasExcludes else { return nil }
        let real = FilerDiscovery.realPath(root)
        return { path, isFolder in
            let path = named(path.hasPrefix(root) ? real + path.dropFirst(root.count) : path)
            return isFolder ? rules.excludesFolder(path) : rules.excludesFile(path)
        }
    }

    /// Whether the rules keep this item from being removed: it is excluded, or it is a folder with something excluded in
    /// it. Reads the folder, so call it off the main thread.
    static func keeps(_ rules: LuskoCleanerRuleSet, _ path: String, isFolder: Bool) -> Bool {
        // The item may be a link itself; only the way to it is followed.
        let place = path as NSString
        let path = named((FilerDiscovery.realPath(place.deletingLastPathComponent) as NSString).appendingPathComponent(place.lastPathComponent))
        return isFolder ? rules.blocksFolder(path) : rules.excludesFile(path)
    }

    /// The user data volume shows the same folders under a longer path; rules are written with the short one.
    static func named(_ path: String) -> String {
        let volume = "/System/Volumes/Data/"
        return path.hasPrefix(volume) ? "/" + path.dropFirst(volume.count) : path
    }
}
