// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The folder name an account mounts under: `~/Cloud/<Name>`
// (docs/lusko/WPH-CLOUD-MOUNT.md Q4, §7.5). Finder shows that folder's name as
// the volume name, so the name must be a legal, readable folder name.
//
// TEST-LINKED and PURE.
//
// Rules:
//   * `/` and `:` become spaces (Finder cannot show them, and `:` is the HFS path
//     separator). Control characters are dropped.
//   * Leading dots are dropped: `.`, `..` and hidden folders are not mount names.
//   * Whitespace is collapsed and trimmed. An empty result becomes `Account`.
//   * At most 64 characters.
//   * Collisions are resolved case-insensitively, because APFS is case-insensitive
//     by default: `Dropbox`, then `Dropbox 2`, `Dropbox 3`, …

import Foundation

enum LuskoCloudMountName {
    static let fallback = "Account"
    static let maxLength = 64

    /// A legal, readable folder name derived from a free-text account label.
    static func sanitise(_ label: String) -> String {
        var cleaned = ""
        for scalar in label.unicodeScalars {
            if scalar == "/" || scalar == ":" {
                cleaned.append(" ")
            } else if scalar.properties.generalCategory == .control {
                continue
            } else {
                cleaned.unicodeScalars.append(scalar)
            }
        }
        // Collapse runs of whitespace, then drop leading dots and spaces.
        let collapsed = cleaned
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        var trimmed = Substring(collapsed)
        while let first = trimmed.first, first == "." || first == " " {
            trimmed = trimmed.dropFirst()
        }
        var result = String(trimmed)
        while result.hasSuffix(" ") || result.hasSuffix(".") {
            result.removeLast()
        }
        if result.count > maxLength {
            result = String(result.prefix(maxLength))
            while result.hasSuffix(" ") { result.removeLast() }
        }
        return result.isEmpty ? fallback : result
    }

    /// A name that is not already taken, case-insensitively. `preferred` is
    /// sanitised first, so the caller can pass a raw label.
    static func resolve(preferred: String, taken: [String]) -> String {
        let base = sanitise(preferred)
        let occupied = Set(taken.map { $0.lowercased() })
        if !occupied.contains(base.lowercased()) { return base }
        var suffix = 2
        while true {
            let candidate = withSuffix(base, suffix)
            if !occupied.contains(candidate.lowercased()) { return candidate }
            suffix += 1
        }
    }

    /// `base + " n"`, shortening `base` first so the result stays within `maxLength`.
    private static func withSuffix(_ base: String, _ number: Int) -> String {
        let tail = " \(number)"
        let room = maxLength - tail.count
        var head = String(base.prefix(room))
        while head.hasSuffix(" ") { head.removeLast() }
        return head + tail
    }
}
