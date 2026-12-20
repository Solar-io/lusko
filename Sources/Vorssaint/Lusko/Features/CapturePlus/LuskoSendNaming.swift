// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. File names for a Send (docs/lusko/WPG-SHOTTR.md §5.2, §8).
//
// TEST-LINKED and PURE. A Send is named the way a Save is named: upstream's own
// pattern setting, through upstream's own `ScreenshotSupport` functions, so the
// two never disagree. What this file adds is the guarantee upstream does not
// give a name: whatever the pattern expands to, the result is ONE path
// component, cannot be hidden, cannot be "." or "..", holds no control
// character and fits a file system's name limit. `LuskoFolderSink` applies the
// same function again to whatever it is handed, so a caller that forgot cannot
// write outside the chosen folder.

import Foundation

enum LuskoSendNaming {
    /// Bytes allowed in the part before the extension. A name is at most 255
    /// bytes on APFS; the extension and a " 9999" uniqueness suffix come on top.
    static let maxStemBytes = 200

    /// The final name for a send: the user's pattern if they set one, else the
    /// default dated name. `number` is the "%#" sequence value the caller read.
    static func fileName(pattern: String, defaultName: String, date: Date, number: Int,
                         fileExtension: String = "png") -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if trimmed.isEmpty {
            raw = defaultName
        } else {
            raw = ScreenshotSupport.expandFileNamePattern(trimmed, date: date, number: number)
                + "." + fileExtension
        }
        return sanitized(raw, fallbackStem: "Screenshot", fileExtension: fileExtension)
    }

    /// The extension a send keeps: "png" or "jpg", read from the name the caller
    /// built. Anything else, a made-up or hostile extension included, is "png",
    /// so the extension that reaches the file system is always one of two
    /// literals and never text from the name (G5, docs/lusko/WPG-SHOTTR.md §22).
    static func outputExtension(of name: String) -> String {
        LuskoOutputFormat(fileExtension: (name as NSString).pathExtension)?.fileExtension ?? "png"
    }

    /// One safe path component. The extension is forced to `fileExtension`;
    /// any extension the input carried is part of the stem and is neutralised
    /// like the rest of it.
    static func sanitized(_ raw: String, fallbackStem: String, fileExtension: String) -> String {
        var name = raw
        // Drop the extension we are about to re-add, so "a.png" is not "a.png.png".
        let suffix = "." + fileExtension
        if name.lowercased().hasSuffix(suffix.lowercased()) { name = String(name.dropLast(suffix.count)) }
        var stem = cleanStem(name)
        if stem.isEmpty { stem = cleanStem(fallbackStem) }
        if stem.isEmpty { stem = "Screenshot" }
        return stem + suffix
    }

    private static func cleanStem(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                continue // includes NUL, newline, tab, escape
            case .format:
                continue // bidi overrides and zero-width characters
            default:
                break
            }
            // A separator would nest or escape; a backslash is legal on macOS
            // but is a separator everywhere a file may be synced to.
            if scalar == "/" || scalar == ":" || scalar == "\\" {
                scalars.append("-")
            } else {
                scalars.append(scalar)
            }
        }
        var stem = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        // Leading dots make the file hidden, and "." / ".." are not names.
        while stem.hasPrefix(".") { stem.removeFirst() }
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        // A trailing dot or space is rewritten by some file systems.
        while stem.hasSuffix(".") || stem.hasSuffix(" ") { stem.removeLast() }
        return truncated(stem, toBytes: maxStemBytes)
    }

    private static func truncated(_ text: String, toBytes limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var result = ""
        var used = 0
        for character in text {
            let size = String(character).utf8.count
            if used + size > limit { break }
            result.append(character)
            used += size
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// True when `name` is already exactly one safe component. Used by the
    /// sink as a tripwire after sanitising: it must never be false there.
    static func isSingleSafeComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.hasPrefix(".")
            && !name.unicodeScalars.contains { $0 == "/" || $0 == "\0" }
    }
}
