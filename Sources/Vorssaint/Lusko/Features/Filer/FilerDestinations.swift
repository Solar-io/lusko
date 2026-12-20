// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The folders Inbox's "Change" popover offers for a row (docs/lusko/WPN-FILER-REBUILD.md §8). PURE and TEST-LINKED apart from the existence check, which
// is a closure so a test can hand it a fixed answer.
//
// The offer is the places the person's templates name (`FilerTemplate.places`), each once, labelled by the folder's own name and never by a path. The
// catalog that scanned the disk for folders to offer the Decide pass went with Decide in Slice 12; "Choose…" in the popover still takes any folder.

import Foundation

struct FilerDestination: Equatable, Sendable, Identifiable {
    /// `d1`, `d2`, ... valid only for the list that made it.
    var key: String
    /// The folder, expanded. Never sent to a provider.
    var path: String
    /// The folder's own name.
    var label: String
    /// 0: the popover draws a flat list.
    var depth: Int
    /// False for a place that is not on disk (yet): choosing it proposes a NEW folder, which the row says.
    var exists: Bool
    var isArchiveRoot: Bool
    var id: String { key }
}

enum FilerDestinationChoices {
    /// How many places one offer lists.
    static let maxEntries = 200

    /// Every place the templates name, once each, in template order.
    static func entries(config: FilerConfig, home: String = NSHomeDirectory(), exists: (String) -> Bool = FilerFolderPolicy.isRealDirectory) -> [FilerDestination] {
        var seen = Set<String>()
        var out: [FilerDestination] = []
        for template in config.templates {
            for place in template.places {
                let path = LuskoRulePaths.expand(place.path, home: home)
                guard seen.insert(path).inserted, out.count < maxEntries else { continue }
                out.append(FilerDestination(key: "d\(out.count + 1)", path: path, label: FilerFolderPolicy.displayName(for: path), depth: 0, exists: exists(path), isArchiveRoot: false))
            }
        }
        return out
    }
}
