// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the folder and file-type rules: include is where to look, exclude is what to leave out, and exclude always
// wins. Types only; the matching is the engine's. TEST-LINKED.
//
// Saved as JSON under `DefaultsKey.cleanerRules`. An empty value means these defaults; a value that cannot be read means
// nothing is scanned or cleaned until it is fixed or reset.

import Foundation

struct LuskoCleanerRules: Codable, Equatable, Sendable {
    var includeFolders = ["~"]
    var excludeFolders: [String] = []
    var includeTypes = ["*"]
    var excludeTypes: [String] = []
}
