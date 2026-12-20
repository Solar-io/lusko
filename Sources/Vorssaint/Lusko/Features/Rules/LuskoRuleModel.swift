// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M1. The folder-rules data model (docs/lusko/PLAN-SOLVE-RAYCAST-RULES.md §M.5).
// PURE, TEST-LINKED: Foundation only.
//
// DECODING IS STRICT ON PURPOSE. An unknown attribute, operator, action or key is a
// decode error that names the offender. It is never "matches nothing" (a typo that
// silently never fires) and never "ignored key" (a typo'd `continueMatchin` that
// silently takes the default). `LuskoConfigDocument` turns a set that fails to
// decode into a named `LuskoConfigProblem`, keeps its raw JSON so it is written back
// untouched, and the runtime does not run it.
//
// WHAT IS DELIBERATELY NOT HERE: a "run script" action. v1 has no script action
// (security decision, the maintainer-pending). The extension point is `LuskoRuleAction.decodeUnsupported`
// below; `{"do":"runScript"}` is rejected with a message that says so.

import Foundation

// MARK: - Small enums

enum LuskoRuleDecoding {
    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    static func fail(_ decoder: Decoder, _ message: String) -> DecodingError {
        .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: message))
    }

    static func rejectUnknownKeys(_ decoder: Decoder, allowed: Set<String>, what: String) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let extra = c.allKeys.map(\.stringValue).filter { !allowed.contains($0) }.sorted()
        if !extra.isEmpty {
            throw fail(decoder, "unknown key\(extra.count > 1 ? "s" : "") \(extra.map { "\"\($0)\"" }.joined(separator: ", ")) in a \(what). Allowed: "
                + allowed.sorted().joined(separator: ", "))
        }
    }
}

enum LuskoRulePaths {
    static func isAbsoluteOrHome(_ path: String) -> Bool {
        path.hasPrefix("/") || path == "~" || path.hasPrefix("~/")
    }

    /// `~` expanded (with the given home), `.`/`..` resolved, no trailing slash.
    static func expand(_ path: String, home: String = NSHomeDirectory()) -> String {
        var p = path
        if p == "~" { p = home } else if p.hasPrefix("~/") { p = home + "/" + p.dropFirst(2) }
        return URL(fileURLWithPath: p).standardizedFileURL.path
    }
}
