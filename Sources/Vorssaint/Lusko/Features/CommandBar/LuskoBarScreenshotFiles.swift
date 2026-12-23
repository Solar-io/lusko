// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Saved screenshot files in the Command Bar: what is asked of Spotlight (the words macOS itself read in each picture), which
// folders, and whether the person has turned it on. TEST-LINKED.
//
// macOS asks for access to a protected folder (the Desktop, Downloads) on the first Spotlight query of it, not only on opening
// a file. So a folder is searched only once the person's own click has asked for it, and the preference is that list of folders.

import Foundation

enum LuskoBarScreenshotFiles {
    /// Every typed word starts a word in the picture, ignoring case and accents. nil below the inside search's length.
    static func expression(for query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard LuskoBarInsideSearch.searchesInside(query), !words.isEmpty else { return nil }
        let clauses = words.map { "kMDItemTextContent == \"\(CommandBarFileSearchSupport.escaped($0))*\"cdw" }
        return (["kMDItemContentTypeTree == \"public.image\""] + clauses).joined(separator: " && ")
    }

    /// Where screenshots are saved: Lusko's folder and macOS's own, each the Desktop unless set to a folder that exists.
    /// The home folder, or one above it, is never searched: it would take in every protected folder.
    static func folders(luskoFolder: String, systemFolder: String, home: String,
                        isDirectory: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        return [luskoFolder, systemFolder].compactMap { raw -> String? in
            var path = (expanding(raw, home: home) as NSString).standardizingPath
            if raw.isEmpty || !isDirectory(path) { path = home + "/Desktop" }
            guard path != "/", path != home, !home.hasPrefix(path + "/") else { return nil }
            return seen.insert(path).inserted ? path : nil
        }
    }

    /// The folders that may be searched: wanted now and already asked about.
    static func granted(_ folders: [String], asked: String) -> [String] {
        let asked = Set(CommandBarFileSearchSupport.decodeList(asked))
        return folders.filter(asked.contains)
    }

    /// Shown as on only while every folder wanted now has been asked about, so a new screenshot folder turns it visibly off.
    static func isOn(_ folders: [String], asked: String) -> Bool {
        !folders.isEmpty && granted(folders, asked: asked).count == folders.count
    }

    /// Whether the saved list already takes in Downloads.
    static func coversDownloads(_ scopes: [String], home: String) -> Bool {
        scopes.contains { scope in
            let path = (expanding(scope, home: home) as NSString).standardizingPath
            return path == home || path == home + "/Downloads"
        }
    }

    /// Its own prefix, so the row follows the screenshot source's switch and not the Files one.
    static func rowID(_ path: String) -> String { "capture.file.\(path)" }

    /// A file made within seconds of a capture that is already listed for the same words is that capture, saved.
    static func isSameShot(_ made: Date?, as captures: [Date]) -> Bool {
        guard let made else { return false }
        return captures.contains { abs($0.timeIntervalSince(made)) <= 5 }
    }

    private static func expanding(_ path: String, home: String) -> String {
        path == "~" ? home : path.hasPrefix("~/") ? home + path.dropFirst() : path
    }
}
