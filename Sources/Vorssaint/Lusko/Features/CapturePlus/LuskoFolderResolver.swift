// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. Finding the folder a local destination points at
// (docs/lusko/WPG-SHOTTR.md §5.2).
//
// TEST-LINKED and PURE (Foundation only). The rule is: bookmark first, path
// second, and if neither finds a folder the answer is `.missing`. There is
// no third step. In particular there is no fall back to the Desktop, Pictures
// or any other folder: a destination that cannot be found is reported, and
// nothing is written anywhere.

import Foundation

enum LuskoFolderResolution: Equatable {
    /// The folder exists. `refreshed` is the destination with its path (and,
    /// when the bookmark went stale, its bookmark) brought up to date; nil
    /// when nothing needs persisting.
    case folder(URL, refreshed: LuskoLocalDestination?)
    case missing
}

struct LuskoFolderResolver {
    /// Resolves bookmark data to a URL and whether it went stale. Injected so
    /// a test can model a bookmark that no longer resolves.
    var resolveBookmark: (Data) -> (url: URL, stale: Bool)?
    /// Makes fresh bookmark data for a folder.
    var makeBookmark: (URL) -> Data?
    /// True when the path is an existing directory (symlinks to a directory
    /// count: the user may have chosen a link on purpose).
    var isDirectory: (String) -> Bool

    /// The real file system.
    static let live = LuskoFolderResolver(
        resolveBookmark: { data in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [],
                                     relativeTo: nil, bookmarkDataIsStale: &stale)
            else { return nil }
            return (url, stale)
        },
        makeBookmark: { url in try? url.bookmarkData() },
        isDirectory: { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                && directory.boolValue
        })

    func resolve(_ destination: LuskoLocalDestination) -> LuskoFolderResolution {
        if let data = destination.bookmark,
           let resolved = resolveBookmark(data),
           isDirectory(resolved.url.path) {
            var refreshed = destination
            var changed = false
            if resolved.url.path != destination.path {
                refreshed.path = resolved.url.path
                changed = true
            }
            if resolved.stale, let fresh = makeBookmark(resolved.url) {
                refreshed.bookmark = fresh
                changed = true
            }
            return .folder(resolved.url, refreshed: changed ? refreshed : nil)
        }
        if destination.path.hasPrefix("/"), isDirectory(destination.path) {
            return .folder(URL(fileURLWithPath: destination.path, isDirectory: true), refreshed: nil)
        }
        return .missing
    }
}

extension LuskoLocalDestination {
    /// A destination for a folder the user just picked. The id is the first
    /// `local-N` not already taken, so two picks never collide.
    static func chosen(_ folder: URL, existingIDs: Set<String>,
                       makeBookmark: (URL) -> Data? = { try? $0.bookmarkData() }) -> LuskoLocalDestination {
        var number = 1
        while existingIDs.contains("local-\(number)") { number += 1 }
        let name = folder.lastPathComponent
        return LuskoLocalDestination(
            id: "local-\(number)",
            label: name.isEmpty ? folder.path : name,
            path: folder.path,
            bookmark: makeBookmark(folder))
    }
}
