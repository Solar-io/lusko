// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Strike window's Today record (Lusko app windows, docs/design/apps, "Strike"). PURE and TEST-LINKED: Foundation only. The window
// (`Surface/LuskoWriterTodayView.swift`) draws what this file says and decides nothing.
//
//   * `LuskoWriterToday`: today's fixes, newest first, and the day's three counts.
//   * `LuskoWriterProofLine`: one fix set like a proof: the words kept, the word struck, then what it became.
//   * `LuskoWriterTodayApps`: which apps the side panel lists, in what order.
//
// PRIVACY (§9). The record grew from the last fix and keeps its rules: it lives in memory only, nothing here is written to disk, sent or
// logged, and `forgetText()` runs wherever the last fix is forgotten (pause, lock, the master switch off), so the text goes with it. Quitting
// drops it with the process. At most `maxRecords` fixes are held. The three counts are numbers, not text: they stay until the day changes or
// Lusko quits.

import Foundation

/// One fix in today's record. Only the words around the change are kept (`proof`), never the whole line.
struct LuskoWriterFixRecord: Equatable, Identifiable {
    var id: Int
    var proof: LuskoWriterProofLine
    /// "Spelling", "Grammar" and so on (`LuskoWriterStrings.fixKind`); nil for a rewrite or a change of no kind a person would name.
    var kind: String?
    /// The words the fix changed, as typed: what "Keep my spelling" can add to the dictionary.
    var changedWords: [String]
    var bundleID: String
    var at: Date
    /// A sentence rewrite (the rewrite lane), drawn with a dashed strike.
    var isRewrite: Bool
    /// Undone in the app since: kept in the list and marked, the way a proof keeps a stet.
    var undone = false

    init(id: Int, fix: LuskoWriterLastFix, at date: Date) {
        self.id = id
        proof = LuskoWriterProofLine.make(before: fix.before, after: fix.line, rewrite: fix.isRewrite)
        kind = fix.isRewrite ? nil : LuskoWriterStrings.fixKind((LuskoWriterAlignment.edits(from: fix.before, to: fix.line) ?? []).map(\.kind))
        changedWords = fix.changedWords
        bundleID = fix.bundleID
        at = date
        isRewrite = fix.isRewrite
    }
}

struct LuskoWriterToday: Equatable {
    static let maxRecords = 50

    /// Newest first.
    private(set) var records: [LuskoWriterFixRecord] = []
    private(set) var fixes = 0
    private(set) var undone = 0
    private(set) var rewrites = 0
    /// When text was last forgotten while there was some: the window says why the fixes before then are not listed.
    private(set) var forgottenAt: Date?
    private(set) var day: Date?
    private var nextID = 0

    init() {}

    /// A fix Strike just made. A "fix" that changed nothing is not one.
    mutating func add(_ fix: LuskoWriterLastFix, at date: Date, calendar: Calendar = .current) {
        roll(to: date, calendar: calendar)
        guard fix.before != fix.line else { return }
        nextID += 1
        records.insert(LuskoWriterFixRecord(id: nextID, fix: fix, at: date), at: 0)
        if records.count > Self.maxRecords { records.removeLast(records.count - Self.maxRecords) }
        fixes += 1
        if fix.isRewrite { rewrites += 1 }
    }

    /// The person undid the newest fix in its app (Cmd-Z, or Undo in the menu). Strike's undo always takes back its latest fix.
    mutating func markUndone(at date: Date, calendar: Calendar = .current) {
        roll(to: date, calendar: calendar)
        guard let index = records.firstIndex(where: { !$0.undone }) else { return }
        records[index].undone = true
        undone += 1
    }

    /// Pause, lock, the master switch off: the text goes, the counts stay.
    mutating func forgetText(at date: Date) {
        guard !records.isEmpty else { return }
        records.removeAll()
        forgottenAt = date
    }

    /// The record as of `date`: a new day starts empty.
    func asOf(_ date: Date, calendar: Calendar = .current) -> LuskoWriterToday {
        guard let day, day != calendar.startOfDay(for: date) else { return self }
        var fresh = LuskoWriterToday()
        fresh.nextID = nextID
        fresh.day = calendar.startOfDay(for: date)
        return fresh
    }

    private mutating func roll(to date: Date, calendar: Calendar) {
        let start = calendar.startOfDay(for: date)
        if day != start { self = asOf(date, calendar: calendar); day = start }
    }
}

/// A fix as the window sets it: the words around it kept, the changed word struck, then what it became. Long lines are cut around
/// the change, so a fix in a long paragraph still reads as one line or two.
struct LuskoWriterProofLine: Equatable {
    enum Piece: Equatable {
        case kept(String)
        case struck(String)
        case added(String)
    }

    var pieces: [Piece]

    /// Characters of context kept either side of a change.
    static let context = 44
    /// A rewrite's two sentences are shown whole up to this many characters each.
    static let rewriteLimit = 240

    static func make(before: String, after: String, rewrite: Bool) -> LuskoWriterProofLine {
        let old = flat(before), new = flat(after)
        guard !rewrite, let edits = LuskoWriterAlignment.edits(from: old, to: new), !edits.isEmpty else { return whole(old, new) }
        let units = Array(old.utf16)
        var pieces = [Piece]()
        var cursor = 0
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let lower = max(cursor, min(edit.range.lowerBound, units.count))
            if lower > cursor { pieces.append(.kept(String(decoding: units[cursor..<lower], as: UTF16.self))) }
            if !edit.old.isEmpty { pieces.append(.struck(edit.old)) }
            if !edit.new.isEmpty { pieces.append(.added(edit.new)) }
            cursor = max(lower, min(edit.range.upperBound, units.count))
        }
        if cursor < units.count { pieces.append(.kept(String(decoding: units[cursor...], as: UTF16.self))) }
        return LuskoWriterProofLine(pieces: cut(pieces))
    }

    /// The line after the fix, for VoiceOver and the tooltip, with what changed first: "arround to around".
    var spoken: String {
        var changes = [String]()
        var index = 0
        while index < pieces.count {
            switch pieces[index] {
            case .struck(let old):
                if index + 1 < pieces.count, case .added(let new) = pieces[index + 1] {
                    changes.append(String(format: LuskoToolWords.text("\u{201C}%@\u{201D} to \u{201C}%@\u{201D}"), old, new))
                    index += 1
                } else {
                    changes.append(String(format: LuskoToolWords.text("removed \u{201C}%@\u{201D}"), old))
                }
            case .added(let new):
                changes.append(String(format: LuskoToolWords.text("added \u{201C}%@\u{201D}"), new))
            case .kept:
                break
            }
            index += 1
        }
        let result = pieces.map { piece -> String in
            switch piece {
            case .kept(let text), .added(let text): return text
            case .struck: return ""
            }
        }.joined()
        return changes.isEmpty ? result : changes.joined(separator: ", ") + ". " + result
    }

    private static func whole(_ old: String, _ new: String) -> LuskoWriterProofLine {
        LuskoWriterProofLine(pieces: [.struck(head(old, rewriteLimit)), .added(head(new, rewriteLimit))])
    }

    private static func flat(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func cut(_ pieces: [Piece]) -> [Piece] {
        pieces.enumerated().map { index, piece in
            guard case .kept(let text) = piece else { return piece }
            if index == 0 { return .kept(tail(text, context)) }
            if index == pieces.count - 1 { return .kept(head(text, context)) }
            guard text.count > 2 * context + 3 else { return piece }
            return .kept(head(text, context) + " " + tail(text, context))
        }
    }

    /// The last `limit` characters, from a word start where one is near, after an ellipsis.
    static func tail(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        var kept = String(text.suffix(limit))
        if let space = kept.firstIndex(of: " "), kept.distance(from: kept.startIndex, to: space) < limit / 2 {
            kept = String(kept[kept.index(after: space)...])
        }
        return "\u{2026}" + kept
    }

    /// The first `limit` characters, to a word end where one is near, before an ellipsis.
    static func head(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        var kept = String(text.prefix(limit))
        if let space = kept.lastIndex(of: " "), kept.distance(from: space, to: kept.endIndex) < limit / 2 {
            kept = String(kept[..<space])
        }
        return kept + "\u{2026}"
    }
}

/// The side panel's apps: the app the person was last in, then the apps fixed today, newest first, then the apps the person set a mode
/// for, then the installed apps with a shipped rule, `limit` in all, none twice. The full table is the Apps page.
enum LuskoWriterTodayApps {
    static let limit = 7

    static func pick(_ entries: [LuskoWriterAppsEntry], first bundleIDs: [String], limit: Int = limit) -> [LuskoWriterAppsEntry] {
        var picked = [LuskoWriterAppsEntry]()
        var seen = Set<String>()
        func take(_ entry: LuskoWriterAppsEntry) {
            guard picked.count < limit, seen.insert(entry.pattern.lowercased()).inserted else { return }
            picked.append(entry)
        }
        for id in bundleIDs {
            let exact = entries.first { !$0.isPattern && $0.pattern.lowercased() == id.lowercased() }
            if let entry = exact ?? entries.first(where: { LuskoWriterAppRules.matches(pattern: $0.pattern, bundleID: id) }) { take(entry) }
        }
        for entry in entries where entry.origin == .custom || entry.origin == .shippedChanged || entry.isAutoSwitched { take(entry) }
        // An entry whose name is its bundle id is an app this Mac does not have (`LuskoWriterAppsModel.entries`).
        for entry in entries where !entry.isPattern && entry.name != entry.pattern { take(entry) }
        return picked
    }
}

extension LuskoWriterToday {
    static let devSampleArgument = "--strike-dev-sample"

    /// DEV-ONLY: a sample day for the window's screenshots, since a test Mac has no Accessibility grant and so no fixes. Made-up sentences,
    /// not anyone's typing, and held in memory like the real record. A release build returns nil whatever it was launched with.
    static func devSample(arguments: [String], isDeveloperBuild: Bool, now: Date, calendar: Calendar = .current) -> LuskoWriterToday? {
        guard isDeveloperBuild, arguments.contains(devSampleArgument) else { return nil }
        var today = LuskoWriterToday()
        func add(_ before: String, _ after: String, _ words: [String], _ app: String, minutesAgo: Double, rewrite: Bool = false) {
            today.add(LuskoWriterLastFix(before: before, line: after, changedWords: words, bundleID: app, isRewrite: rewrite),
                      at: now.addingTimeInterval(-60 * minutesAgo), calendar: calendar)
        }
        add("Sounds good see you at 7", "Sounds good, see you at 7.", [], "com.apple.MobileSMS", minutesAgo: 99)
        add("I need this done today, no excuses.", "Could we get this finished today? It\u{2019}s blocking the release.", [], "com.apple.Notes",
            minutesAgo: 71, rewrite: true)
        add("Can we push the review untill Monday?", "Can we push the review until Monday?", ["untill"], "com.apple.mail", minutesAgo: 46)
        today.markUndone(at: now.addingTimeInterval(-60 * 45), calendar: calendar)
        add("Thanks for the quick reponse. I\u{2019}ve attached the signed lease.", "Thanks for the quick response. I\u{2019}ve attached the signed lease.",
            ["reponse"], "com.apple.mail", minutesAgo: 29)
        add("Running late, I\u{2019}ll be there arround 7.", "Running late, I\u{2019}ll be there around 7.", ["arround"], "com.apple.MobileSMS",
            minutesAgo: 0)
        return today
    }
}
