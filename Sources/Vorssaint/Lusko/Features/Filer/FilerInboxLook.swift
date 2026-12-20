// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What an Inbox row and the inspector show, line by line (docs/lusko/filer-design/Main.dc.html). PURE and TEST-LINKED: Foundation only. The views in
// `Surface/` draw these lines and decide nothing: which line a row carries is a rule, and a rule here can be tested without a window.

import Foundation

/// Where the mark on the certainty rail sits (the board's `cert()`): high for Sure, level for Fairly sure, low and hollow for Unsure, and no mark at
/// all when Filer has no opinion.
enum FilerCertaintyCap: Equatable, Sendable { case top, middle, bottomHollow, none }

extension FilerCertainty {
    var cap: FilerCertaintyCap {
        switch self {
        case .sure: return .top
        case .fair: return .middle
        case .unsure: return .bottomHollow
        case .none, .unread, .proposed: return .none
        }
    }

    /// Drawn in the warning color and semibold (the board's `.cert.u`).
    var warns: Bool { self == .unsure || self == .unread }
}

enum FilerInboxLook {
    /// The destination is the group's title in By folder, so a row repeats it only when it has something to add: a folder the person chose, or a new one
    /// in Needs a look, where rows go to different places and the title is no folder at all. (A group that is one new folder says so in its title.) The
    /// other two modes have no such title, so every row that has a destination shows it.
    static func showsDestination(_ row: FilerInboxRow, mode: FilerInboxMode) -> Bool {
        guard !row.destination.isEmpty else { return false }
        return mode != .folder || row.destEdited || (row.destinationIsNew && row.bucket == .look)
    }

    /// The line under the file's name: what is in it, or why that is not known. Nil when there is nothing to say.
    static func detail(_ row: FilerInboxRow) -> String? {
        if !row.description.isEmpty { return row.description }
        if row.bucket == .notRead { return row.why }
        return row.onlyName ? onlyNameLine : nil
    }

    static let onlyNameLine = "Only its name and type were used."

    /// "What's in it" in the inspector. Why a file was not read is said under "Why here", once.
    static func contents(_ row: FilerInboxRow) -> String {
        if !row.description.isEmpty { return row.description }
        return row.onlyName ? onlyNameLine : "Filer has no description of this file."
    }

    /// The rule line in "Will become". A row with a problem says the problem there instead, and a file that was not read has no rule.
    static func ruleLine(_ row: FilerInboxRow) -> String? {
        row.problem == nil && !row.rule.isEmpty ? row.rule : nil
    }

    /// The name as it stands, for the inspector's field: the new one, or the file's own.
    static func shownName(_ row: FilerInboxRow) -> String { row.newName ?? row.file }

    /// "Was Scan_0047.pdf", or "Keeps its name".
    static func wasLine(_ row: FilerInboxRow) -> String { row.keepsName ? FilerInboxCopy.keepsName : "Was \(row.file)" }

    /// "2.1 MB · Downloads, today".
    static func originLine(_ row: FilerInboxRow) -> String { "\(row.sizeText) · \(row.from), \(row.when)" }

    /// The hand-edit mark in words, for its tooltip and for VoiceOver. Nil when the row is as Filer left it.
    static func handEdit(_ row: FilerInboxRow) -> String? {
        switch (row.nameEdited, row.destEdited) {
        case (true, true): return "You changed the name and folder. Re-checks keep them."
        case (true, false): return "You changed the name. Re-checks keep it."
        case (false, true): return "You chose the folder. Re-checks keep it."
        case (false, false): return nil
        }
    }

    /// The Inbox's headline: "12 files wait for you", "1 file waits for you", or the empty line.
    static func headline(total: Int) -> String {
        switch total {
        case 0: return "Nothing waits for you"
        case 1: return "1 file waits for you"
        default: return "\(total.formatted()) files wait for you"
        }
    }

    /// The line under it: the promise first, then how many need a look.
    static func lede(needLook: Int) -> String {
        let promise = "Nothing moves until you approve."
        switch needLook {
        case 0: return promise
        case 1: return promise + " 1 needs a look."
        default: return promise + " \(needLook.formatted()) need a look."
        }
    }

    /// A group in By how sure is a certainty ("c-sure"); nil for any other group.
    static func certainty(sectionID: String) -> FilerCertainty? {
        guard sectionID.hasPrefix("c-") else { return nil }
        return FilerCertainty(rawValue: String(sectionID.dropFirst(2)))
    }

    private static let pictureTypes: Set<String> = ["PNG", "JPG", "JPEG", "HEIC", "HEIF", "GIF", "TIFF", "TIF", "BMP", "WEBP"]

    /// A screenshot or photo draws the picture tile, everything else the paper one (the board's `.thumb.img`).
    static func isPicture(ext: String) -> Bool { pictureTypes.contains(ext) }
}
