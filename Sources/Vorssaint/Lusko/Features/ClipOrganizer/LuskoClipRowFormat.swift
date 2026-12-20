// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §10.2, §10.5). The words a row shows, worked out from the row: how old it is, a link's host and cleaned
// path, what a file row or an image row is called. Pure and TEST-LINKED, so a row only draws these. English only, like `LuskoClipStrings`.

import Foundation

enum LuskoClipRowFormat {
    /// "Now", "4m", "2h", "Yesterday", "Mon", "Oct 12", "Oct 12, 2024": short enough for the column it sits in, and never a ticking label, which would cost a
    /// timer per row.
    static func age(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return LuskoClipStrings.ageNow }
        if seconds < 3_600 { return "\(Int(seconds / 60))m" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3_600))h" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return LuskoClipStrings.ageYesterday }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if days > 1, days < 7 {
            formatter.dateFormat = "EEE"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            formatter.dateFormat = "MMM d"
        } else {
            formatter.dateFormat = "MMM d, yyyy"
        }
        return formatter.string(from: date)
    }

    /// A link as a person reads it: the host without "www.", then the rest of the cleaned address. Falls back to the text when it is not a single address.
    /// `address` is what paste sends for the row (`LuskoClipLinkPaste.shown`); without it the stored clean address is used.
    static func link(_ row: LuskoClipRow, address: String? = nil) -> (host: String, path: String) {
        let text = address ?? row.cleanURL ?? row.preview
        guard let components = URLComponents(string: text), let host = components.host, !host.isEmpty else { return (row.preview, "") }
        var path = components.percentEncodedPath
        if path == "/" { path = "" }
        if let query = components.percentEncodedQuery, !query.isEmpty { path += "?" + query }
        if let fragment = components.percentEncodedFragment, !fragment.isEmpty { path += "#" + fragment }
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, path)
    }

    /// A file row's preview is its names joined with ", ".
    static func fileCount(_ row: LuskoClipRow) -> Int {
        row.preview.isEmpty ? 0 : row.preview.components(separatedBy: ", ").count
    }

    /// One file's name, or "3 files" with the names beside it.
    static func file(_ row: LuskoClipRow) -> (title: String, detail: String) {
        let count = fileCount(row)
        return count > 1 ? (LuskoClipStrings.fileCount(count), row.preview) : (row.preview, "")
    }

    /// "Image · 1280 × 720", the row's own dimensions when it has them.
    static func image(_ row: LuskoClipRow) -> String {
        guard let width = row.imageWidth, let height = row.imageHeight else { return LuskoClipStrings.imageLabel }
        return "\(LuskoClipStrings.imageLabel) · \(width) × \(height)"
    }

    /// The dimensions alone, for a tile.
    static func dimensions(_ row: LuskoClipRow) -> String? {
        guard let width = row.imageWidth, let height = row.imageHeight else { return nil }
        return "\(width) × \(height)"
    }

    /// The characters and lines of a body, for the preview's details.
    static func size(of text: String) -> String {
        let characters = text.count
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let count = characters.formatted()
        return lines > 1 ? LuskoClipStrings.textSize(characters: count, lines: lines.formatted()) : LuskoClipStrings.textSize(characters: count)
    }
}
