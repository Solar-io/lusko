// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Open File / Open With / drop on the Dock icon (matrix row C16,
// docs/lusko/WPG-SHOTTR.md section 22).
//
// TEST-LINKED and PURE (Foundation only). Finder, the Dock and the open panel
// hand us URLs the person chose, but "Open With" can also be driven by another
// program, so every path goes through the same check the AppleScript `open image`
// command uses (`LuskoOpenImage.source`): absolute, an image extension, a regular
// file, within the size cap, no NUL. On top of that, one gesture opens at most
// `maxFilesAtOnce` editors, so a selection of a thousand photos cannot open a
// thousand windows.

import Foundation

enum LuskoOpenFile {
    static let maxFilesAtOnce = 8

    struct Plan: Equatable, Sendable {
        /// Resolved absolute paths to open, in the order given.
        var accepted: [String]
        /// Paths refused by the image check (not counting the over-the-cap ones).
        var rejected: Int
        /// Valid paths past the cap, not opened.
        var skippedOverCap: Int
    }

    static func plan(paths: [String], home: String, facts: (String) -> LuskoFileFacts) -> Plan {
        var plan = Plan(accepted: [], rejected: 0, skippedOverCap: 0)
        var seen: Set<String> = []
        for path in paths {
            switch LuskoOpenImage.source(path: path, clipboard: false, home: home, facts: facts) {
            case .success(.file(let resolved)):
                guard seen.insert(resolved).inserted else { continue }   // the same file twice opens once
                if plan.accepted.count < maxFilesAtOnce {
                    plan.accepted.append(resolved)
                } else {
                    plan.skippedOverCap += 1
                }
            case .success(.clipboard), .failure:
                plan.rejected += 1
            }
        }
        return plan
    }
}
