// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where a proposal sits in Inbox and how sure Filer was, and the dated Archive folder (docs/lusko/WPN-FILER-REBUILD.md §7). PURE and TEST-LINKED.
//
// The Decide pass that chose a bucket from the model's outcome is gone (Slice 12): the organizer places, holds or proposes Trash itself
// (`FilerOrganizer`), and an unread file waits in Inbox (`FilerProposalComposer.notRead`). A row stored as an `idea` by an older build reads back as
// `unsure` (see `FilerProposalStore`), so it waits for a person like the rest.

import Foundation

/// Where a proposal sits in Inbox. Stored as text in `proposal.bucket`.
enum FilerBucket: String, Equatable, Sendable, CaseIterable {
    case file, archive, trash, look
    case notRead = "not_read"
}

/// How sure Filer is, as stored in `proposal.sure` and shown as a word.
enum FilerCertainty: String, Equatable, Sendable, CaseIterable {
    case sure, fair, unsure, none, unread
    /// The organize pass proposed it and said nothing about how sure it was. `sure` drives nothing (§0.2), so there is no rail and no warning.
    case proposed

    /// The word on the boards (Main.dc.html `cert()`): "Sure", "Fairly sure", "Unsure", "No rule fits", and "Not read" (Preview's word).
    var word: String {
        switch self {
        case .sure: return LuskoToolWords.text("Sure")
        case .fair: return LuskoToolWords.text("Fairly sure")
        case .unsure: return LuskoToolWords.text("Unsure")
        case .none: return LuskoToolWords.text("No rule fits")
        case .unread: return LuskoToolWords.text("Not read")
        case .proposed: return LuskoToolWords.text("Proposed")
        }
    }
}

enum FilerCatchAll {
    // MARK: the Archive folder

    /// The dated folder name for `date` under the person's pattern ("MMMM yyyy" gives "October 2026"). A pattern that would put a slash, a dot
    /// at the start or nothing at all in a folder name falls back to "yyyy-MM": a setting cannot make Archive leave its folder.
    static func archiveFolderName(pattern: String, date: Date, locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = .current) -> String {
        func format(_ text: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateFormat = text
            return formatter.string(from: date).trimmingCharacters(in: .whitespaces)
        }
        let named = format(pattern)
        if named.isEmpty || named.contains("/") || named.contains(":") || named.hasPrefix(".") { return format("yyyy-MM") }
        return named
    }

    /// Archive's folder for `date`: the root, then the dated folder. Both as the person wrote the root (`~` kept); the caller expands it.
    static func archiveDestination(settings: FilerWhenNothingFits, date: Date, locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = .current) -> String {
        let root = settings.archiveFolder.hasSuffix("/") ? String(settings.archiveFolder.dropLast()) : settings.archiveFolder
        return root + "/" + archiveFolderName(pattern: settings.archivePattern, date: date, locale: locale, timeZone: timeZone)
    }
}
