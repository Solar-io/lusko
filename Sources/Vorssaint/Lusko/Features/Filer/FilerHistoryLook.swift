// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What the History page says (docs/lusko/filer-design/History.dc.html, docs/lusko/WPN-FILER-REBUILD.md Slice 5). PURE and TEST-LINKED: Foundation only. Runs by day, a file's two
// places, and the words for a run that cannot be fully put back. Whether a file can be put back comes from `FilerApplier.undoStatus`, read from the disk when a run is opened.

import Foundation

/// One line of a run: where a file was, where it went, and what can still be done about it.
struct FilerHistoryLine: Identifiable, Equatable, Sendable {
    var id: Int64
    var fromName: String
    var fromFolder: String
    var toName: String
    var toFolder: String
    var fromPath: String
    var toPath: String
    /// `done`, `failed`, `undone` or `planned`.
    var state: String
    /// `move`, `copy`, `trash`, `note` or `mapping`.
    var op: String
    var description: String
    var note: String
    /// Why Undo cannot put this one back right now, or nil.
    var blocked: String?
    /// Undone, and the file is still where Redo would take it from, with nothing where it would land.
    var redoable = false

    var isMapping: Bool { op == "mapping" }
    var isNote: Bool { op == "note" }
    /// A list the run wrote, or a note in the sync server: there was no file to move, so it has one place, not two.
    var hasOnePlace: Bool { isMapping || isNote }
    var ext: String { isNote ? "NOTE" : (fromName as NSString).pathExtension.uppercased() }

    /// The tag on a row that differs from the rest of its run. A file that simply went where the run says carries none.
    var tag: String? {
        switch state {
        case "done": return nil
        case "undone":
            if isNote { return LuskoToolWords.text("ARCHIVED") }
            // A copy's undo sends the copy to the Trash. A file the run sent to the Trash comes back out of it.
            return op == "copy" || isMapping ? LuskoToolWords.text("IN TRASH") : LuskoToolWords.text("PUT BACK")
        case "failed": return isNote ? LuskoToolWords.text("NOT MADE") : LuskoToolWords.text("NOT MOVED")
        default: return LuskoToolWords.text("UNSETTLED")
        }
    }

    /// Show finds it where it is now.
    var whereItIs: String { state == "done" ? toPath : fromPath }
    /// A note is in the sync server, not in Finder.
    var showable: Bool { !isNote && (state != "failed" || !fromPath.isEmpty) }
}

/// A folder a run made that is empty again. Decision 18: it is listed and left.
struct FilerHistoryFolder: Identifiable, Equatable, Sendable {
    var path: String
    var shown: String
    var id: String { path }
}

struct FilerHistoryRun: Identifiable, Equatable, Sendable {
    var id: Int64
    var title: String
    var time: String
    /// The clock today, a word after that, for a line with no day above it.
    var shortWhen: String
    var summary: String
    /// Under the title in the list. The title has the count, so a plain run says where it came from.
    var listLine: String
    var started: Date
    /// The moment and how the run came to be, for the top of its page.
    var detail: String
    var kind: String
    var done = 0
    var undone = 0
    var failed = 0

    var canUndo: Bool { done > 0 }
    var canRedo = false
    /// Short status for the list. Files that were all undone say so; a run with nothing to report says nothing.
    var tag: String? {
        guard undone > 0 else { return nil }
        return done == 0 ? LuskoToolWords.text("UNDONE") : String(format: LuskoToolWords.text("%@ UNDONE"), undone.formatted())
    }
}

struct FilerHistoryDay: Identifiable, Equatable, Sendable {
    var label: String
    var runs: [FilerHistoryRun]
    var id: String { label }
}

enum FilerHistoryLook {
    /// A run's list column: the board's 316 when there is room, and never so wide that a file's two places have none.
    static func listWidth(pageWidth: CGFloat) -> CGFloat { min(316, max(250, pageWidth * 0.33)) }

    static func dayLabel(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return LuskoToolWords.text("Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return LuskoToolWords.text("Yesterday") }
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = LuskoToolWords.locale(Locale(identifier: "en_GB"))
        format.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "EEEEdMMMM" : "dMMMMyyyy")
        return format.string(from: date).replacingOccurrences(of: ",", with: "")
    }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = LuskoToolWords.locale()
        format.timeStyle = .short
        format.dateStyle = .none
        return format.string(from: date)
    }

    /// For a line with no day above it.
    static func shortWhen(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return clock(date, calendar: calendar) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return LuskoToolWords.text("Yesterday") }
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = LuskoToolWords.locale(Locale(identifier: "en_GB"))
        format.setLocalizedDateFormatFromTemplate("dMMM")
        return format.string(from: date)
    }

    /// "Moved 12", "2 put back", "1 did not move".
    static func summary(_ info: FilerRunInfo) -> String {
        var parts: [String] = []
        // A note counts as a note, not as a file.
        let moved = info.done + info.undone - info.notes
        let back = info.undone - info.notesUndone
        let failed = info.failed - info.notesFailed
        if moved > 0 { parts.append(FilerBenchLook.plural(moved, "file")) }
        if back > 0 { parts.append(back == moved ? LuskoToolWords.text("all put back") : String(format: LuskoToolWords.text("%@ put back"), "\(back.formatted())")) }
        if failed > 0 { parts.append(String(format: LuskoToolWords.text("%@ did not move"), "\(failed.formatted())")) }
        if info.notes > 0 { parts.append(FilerBenchLook.plural(info.notes, "note") + (info.notesUndone == 0 ? "" : String(format: LuskoToolWords.text(" (%@ archived)"), "\(info.notesUndone.formatted())"))) }
        if info.notesFailed > 0 { parts.append(String(format: LuskoToolWords.text("%@ not made"), "\(FilerBenchLook.plural(info.notesFailed, "note"))")) }
        return parts.isEmpty ? LuskoToolWords.text("Nothing moved") : parts.joined(separator: ", ")
    }

    /// Where a run came from, for the list.
    static func from(_ info: FilerRunInfo) -> String {
        if info.kind == "automatic" { return LuskoToolWords.text("Filed by Auto") }
        if info.kind == "redo" { return LuskoToolWords.text("Redone from History") }
        if info.source == "inbox" { return LuskoToolWords.text("From Inbox") }
        if info.source.hasPrefix("preview:") { return LuskoToolWords.text("From Preview") }
        return summary(info)
    }

    /// How a run came to be.
    static func origin(_ info: FilerRunInfo) -> String {
        if info.kind == "automatic" { return LuskoToolWords.text("Filed by the folder's Auto switch.") }
        if info.kind == "redo" { return LuskoToolWords.text("Redone from History.") }
        if info.source == "inbox" { return LuskoToolWords.text("Approved in Inbox.") }
        if info.source.hasPrefix("preview:") { return LuskoToolWords.text("Applied from Preview.") }
        return ""
    }

    static func run(_ info: FilerRunInfo, now: Date, calendar: Calendar = .current) -> FilerHistoryRun {
        let started = Date(timeIntervalSince1970: info.startedAt)
        let time = clock(started, calendar: calendar)
        let moment = String(format: LuskoToolWords.text("%@ at %@."), "\(dayLabel(started, now: now, calendar: calendar))", "\(time)")
        let origin = origin(info)
        return FilerHistoryRun(id: info.id, title: info.title.isEmpty ? LuskoToolWords.text("A run") : info.title, time: time, shortWhen: shortWhen(started, now: now, calendar: calendar), summary: summary(info), listLine: info.undone > 0 || info.failed > 0 ? summary(info) : from(info), started: started,
                               detail: origin.isEmpty ? moment : "\(moment) \(origin)",
                               kind: info.kind, done: info.done, undone: info.undone, failed: info.failed, canRedo: info.redoable > 0)
    }

    /// Runs by day, newest first, in the order they came.
    static func days(_ runs: [FilerHistoryRun], now: Date, calendar: Calendar = .current) -> [FilerHistoryDay] {
        var out: [FilerHistoryDay] = []
        for run in runs {
            let label = dayLabel(run.started, now: now, calendar: calendar)
            if out.last?.label == label { out[out.count - 1].runs.append(run) } else { out.append(FilerHistoryDay(label: label, runs: [run])) }
        }
        return out
    }

    /// A line from what was stored. The two folders are shown as the Inbox shows paths, a note by where it went in the sync server, and a file in the Trash by the word.
    static func line(_ file: FilerRunFile, blocked: String?, redoable: Bool = false, home: String) -> FilerHistoryLine {
        func parent(_ path: String) -> String { path.isEmpty ? "" : FilerInboxLayout.displayPath((path as NSString).deletingLastPathComponent, home: home) }
        func leaf(_ path: String) -> String { (path as NSString).lastPathComponent }
        let fromFolder = file.op == "note" ? file.toPath : parent(file.fromPath)
        return FilerHistoryLine(id: file.id, fromName: file.fromPath.isEmpty ? file.name : leaf(file.fromPath), fromFolder: fromFolder, toName: leaf(file.toPath), toFolder: file.op == "trash" ? LuskoToolWords.text("Trash") : parent(file.toPath), fromPath: file.fromPath,
                                toPath: file.toPath, state: file.state, op: file.op, description: file.description, note: file.note, blocked: blocked, redoable: redoable)
    }

    /// Files that cannot go back come first: the band says how many, and these are the ones to look at. The rest keep the run's order.
    static func ordered(_ lines: [FilerHistoryLine]) -> [FilerHistoryLine] { lines.filter { $0.blocked != nil } + lines.filter { $0.blocked == nil } }

    /// The band at the top of a run with files that cannot go back. Nothing is said when every file can.
    static func blockedBanner(lines: [FilerHistoryLine]) -> String? {
        let files = lines.filter { !$0.hasOnePlace }
        let blocked = files.filter { $0.blocked != nil }
        guard !blocked.isEmpty else { return nil }
        let left = files.filter { $0.state == "done" && $0.blocked == nil }.count
        // A file gone from the Trash did not stay anywhere Filer put it. One macOS would not let out is still in there, so the band says only what is true of them all.
        let trash = blocked.allSatisfy { $0.op == "trash" }
        let where_ = blocked.allSatisfy { LuskoToolWords.isWritten($0.blocked, "Can't put this back: it is no longer in the Trash.") } ? LuskoToolWords.text("They are no longer in the Trash.") : (trash ? LuskoToolWords.text("They stay where they are.") : LuskoToolWords.text("They stay where Filer moved them."))
        let tail = left == 0 ? where_ : String(format: LuskoToolWords.text("%@ Everything else can be undone."), "\(where_)")
        return String(format: LuskoToolWords.text("%@ of %@ can’t be put back. %@"), "\(blocked.count.formatted())", "\(FilerBenchLook.plural(files.count, "file"))", "\(tail)")
    }

    /// The Undo button's word: it says so once there is nothing left to undo.
    static func undoLabel(lines: [FilerHistoryLine], run: FilerHistoryRun) -> String {
        if !lines.isEmpty, !lines.contains(where: { $0.state == "done" }) { return run.undone > 0 ? LuskoToolWords.text("Run Undone") : LuskoToolWords.text("Undo Run") }
        return LuskoToolWords.text("Undo Run")
    }

    static func canUndo(lines: [FilerHistoryLine]) -> Bool { lines.contains { $0.state == "done" && $0.blocked == nil } }

    static func canRedo(lines: [FilerHistoryLine]) -> Bool { lines.contains(where: \.redoable) }

    static func undoHelp(isCopy: Bool, hasNotes: Bool = false) -> String {
        let files = isCopy ? LuskoToolWords.text("Sends the copies this run made to the Trash. The originals never moved.") : LuskoToolWords.text("Puts every file back that is still where this run left it. Nothing is replaced and no folder is made.")
        return hasNotes ? files + LuskoToolWords.text(" Its notes are archived in the sync server, never deleted.") : files
    }

    static func emptyFoldersLine(_ count: Int) -> String {
        count == 1 ? LuskoToolWords.text("1 empty folder this run made is still there.") : String(format: LuskoToolWords.text("%@ empty folders this run made are still there."), "\(count.formatted())")
    }
}
