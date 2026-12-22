// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the person's own words and a model's file name pass through before they are sent or used (docs/lusko/WPN-FILER-REBUILD.md §0.13).
// Foundation and the AI client only, TEST-LINKED. It was the Decide request's file; the request and its reply parser went with Decide in Slice 12.
//
// `FilerModelText` rewrites a sentence so that nothing that locates a file on this Mac goes out (decision 1): `~/…`, `/Users/…`, other absolute
// paths, `file://` URLs, a stray `~`, and the account name. `FilerNameCheck` judges a file or folder name a model proposed: plain, one component,
// the extension kept.

import Foundation

enum FilerModelText {
    /// Replaces everything in a sentence that locates something on THIS Mac (decision 1): `~/…`, `/Users/…`, other absolute paths and `file://`
    /// URLs become a neutral phrase, a stray `~` goes, and the account name and home folder name are replaced wherever they stand as words.
    /// Relative folder words ("Documents/Finance") stay: they are the person's own wording and carry no location.
    static func rewrite(_ text: String, account: String = NSUserName(), home: String = NSHomeDirectory()) -> String {
        // `paths(in:)` runs a path to the end of the line, because folder names hold spaces. That is right for finding them and wrong for
        // sending: the words after "~/Documents/Home" in "put receipts in ~/Documents/Home and name them Vendor - Date" are the person's
        // instruction. What locates something on this Mac is the rooted start of the path, which has no spaces, so only that is replaced:
        // up to the first space, or to the closing quote when the path was quoted. Then the search goes on from there, because the greedy
        // match would otherwise hide every later path on the same line.
        var result = ""
        var rest = text
        while let found = LuskoOrganizerRuleText.paths(in: rest).first {
            var range = found.range
            let quoted = range.lowerBound > rest.startIndex && "\"'\u{201C}\u{2018}".contains(rest[rest.index(before: range.lowerBound)])
            if !quoted, let space = rest[range].firstIndex(where: { $0.isWhitespace }) {
                var end = space
                while end > range.lowerBound, ".,;:!?)]}".contains(rest[rest.index(before: end)]) { end = rest.index(before: end) }
                range = range.lowerBound..<end
            }
            result += rest[..<range.lowerBound] + "[a folder on this Mac]"
            rest = String(rest[range.upperBound...])
        }
        result += rest
        if !home.isEmpty, home != "/" { result = result.replacingOccurrences(of: home, with: "[a folder on this Mac]") }
        if account.count >= 2 {
            let pattern = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: account) + "(?![A-Za-z0-9_])"
            result = result.replacingOccurrences(of: pattern, with: "[me]", options: [.regularExpression, .caseInsensitive])
        }
        result = result.replacingOccurrences(of: "~", with: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The same, made safe to put inside a fence: angle brackets replaced so the text cannot spell a closing fence, and capped.
    static func fenced(_ text: String, nonce: String, limit: Int, account: String = NSUserName(), home: String = NSHomeDirectory()) -> String {
        let cleaned = FilerDescribePrompt.clean(rewrite(text, account: account, home: home), limit: limit)
        return LuskoOrganizerPrompt.neutralize(cleaned, nonce: nonce)
    }
}

// MARK: names that may be proposed

enum FilerNameCheck {
    static let maxNameCharacters = 120
    static let maxFolderCharacters = 60

    /// Why `name` may not be a file name here, or nil. Plain words, never the name itself.
    static func problem(forFileName name: String, original: String) -> String? {
        if let why = commonProblem(name, limit: maxNameCharacters) { return why }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext != (original as NSString).pathExtension.lowercased() { return LuskoToolWords.text("Filer suggested a name that changes the file's type.") }
        return nil
    }

    /// Why `name` may not be the name of a new folder (one component, nothing that climbs out), or nil.
    static func problem(forFolderName name: String) -> String? {
        commonProblem(name, limit: maxFolderCharacters).map { _ in LuskoToolWords.text("Filer suggested a folder name that cannot be used.") }
    }

    private static func commonProblem(_ name: String, limit: Int) -> String? {
        let bad = LuskoToolWords.text("Filer suggested a name that cannot be used.")
        guard !name.isEmpty, name.count <= limit else { return bad }
        guard !name.hasPrefix("."), !name.hasPrefix(" "), !name.hasSuffix(" "), !name.hasSuffix("."), !name.contains("..") else { return bad }
        for scalar in name.unicodeScalars {
            if LuskoOrganizerNames.isUnsafe(scalar) { return bad }
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "~" || scalar == "<" || scalar == ">" || scalar == "|" || scalar == "\"" || scalar == "*" || scalar == "?" { return bad }
        }
        return nil
    }

    /// The name with the file's own extension spelling (`.PDF` stays `.PDF`), once it passed.
    static func normalised(_ name: String, original: String) -> String {
        let originalExt = (original as NSString).pathExtension
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, ext != originalExt else { return name }
        return ((name as NSString).deletingPathExtension as NSString).appendingPathExtension(originalExt) ?? name
    }
}

// MARK: the request
