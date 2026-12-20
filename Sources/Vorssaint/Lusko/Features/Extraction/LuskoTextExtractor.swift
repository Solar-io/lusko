// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1). Plain text, Markdown, CSV, JSON and source
// code: the first N bytes only, with the encoding sniffed. The file is never read past the budget.
// Test-linked.

import Foundation

enum LuskoTextExtractor {
    static let textExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "csv", "tsv", "json", "xml", "html", "htm", "yaml", "yml", "log", "rtf", "ini", "toml",
        "swift", "py", "js", "ts", "tsx", "jsx", "c", "h", "m", "cpp", "hpp", "java", "kt", "go", "rs", "rb", "php", "sh", "zsh", "sql", "css", "tex", "srt", "vtt",
    ]

    enum Read: Equatable, Sendable {
        case text(String, truncated: Bool)
        /// A pipe, device, socket or directory: never opened for reading.
        case notRegular
        case unreadable
    }

    /// Reads at most `maxBytes` (+ a few for a split character) from the start of a REGULAR file. The descriptor is
    /// opened non-blocking and checked with fstat first, so a FIFO or a device cannot hang the caller.
    static func read(_ url: URL, maxBytes: Int) -> Read {
        guard let descriptor = LuskoFileGuard.openRegular(url.path) else {
            return !FileManager.default.fileExists(atPath: url.path) || LuskoFileGuard.isRegularFile(url.path) ? .unreadable : .notRegular
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // Four extra bytes so a character split at the budget can still be decoded, then cut by the budget.
        guard let data = try? handle.read(upToCount: maxBytes + 4) else { return .unreadable }
        let hasMore = data.count > maxBytes
        let decoded = decode(data, cutAtEnd: hasMore)
        let cut = LuskoTextBudget.cut(decoded, toBytes: maxBytes)
        return .text(cut.text, truncated: cut.truncated || hasMore)
    }

    /// UTF-8 first (with or without BOM), then UTF-16 when a BOM says so, then Windows-1252 style Latin-1
    /// (which accepts every byte), so an old text file still yields text instead of nothing.
    static func decode(_ data: Data, cutAtEnd: Bool = false) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) { return s }
        var body = data
        if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        if let s = String(data: body, encoding: .utf8) { return s }
        // A multi-byte character cut by the read (only possible when the file continues): drop up to three
        // trailing bytes and retry. A short file that fails UTF-8 is a legacy encoding, not a cut one.
        for drop in 1...3 where cutAtEnd && body.count > drop {
            if let s = String(data: body.dropLast(drop), encoding: .utf8) { return s }
        }
        return String(data: body, encoding: .isoLatin1) ?? ""
    }
}
