// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Filer says outside its window: the menu bar panel (docs/lusko/filer-design/Panel.dc.html) and notifications (docs/lusko/WPN-FILER-REBUILD.md Slice 6). PURE and TEST-LINKED:
// Foundation only. A notification is COUNTS ONLY: `FilerNoticeTally` holds integers and nothing else, so no file or folder name can reach one.

import Foundation

enum FilerPanelLook {
    /// The line beside Pause.
    static func status(folders: Int, paused: Bool, problem: String?) -> String {
        if problem != nil { return LuskoToolWords.text("Needs a look") }
        if paused { return LuskoToolWords.text("Paused") }
        return folders == 0 ? LuskoToolWords.text("No folders yet") : String(format: LuskoToolWords.text("Watching %@"), "\(FilerBenchLook.plural(folders, "folder"))")
    }

    /// What the drop target says while Filer is at work, or nil when it is free to say "Drop files here".
    static func busy(_ status: FilerReadStatus) -> String? {
        switch status {
        case .reading(let left) where left > 0: return String(format: LuskoToolWords.text("Reading %@"), "\(FilerBenchLook.plural(left, "file"))")
        case .deciding(let left) where left > 0: return String(format: LuskoToolWords.text("Choosing places for %@"), "\(FilerBenchLook.plural(left, "file"))")
        default: return nil
        }
    }

    static func review(_ count: Int) -> String { count == 0 ? LuskoToolWords.text("Nothing to review") : String(format: LuskoToolWords.text("%@ to review"), "\(count.formatted())") }

    static func needLook(_ count: Int) -> String? { count == 0 ? nil : String(format: count == 1 ? LuskoToolWords.text("%@ needs a look") : LuskoToolWords.text("%@ need a look"), "\(count.formatted())") }

    static func stopped(_ name: String) -> String { String(format: LuskoToolWords.text("%@ stopped at its hourly limit"), "\(name)") }

    static func when(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return LuskoToolWords.text("Just now") }
        let format = RelativeDateTimeFormatter()
        format.locale = LuskoToolWords.locale()
        format.unitsStyle = .full
        let words = format.localizedString(for: date, relativeTo: now)
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// What has happened since the last notification. Only counts go in, so only counts come out.
struct FilerNoticeTally: Equatable, Sendable {
    /// Quiet this long, and what has built up is said once, so a burst of arrivals is one notification.
    static let settleSeconds = 20.0

    var filed = 0
    var waiting = 0
    var stopped = 0
    var notes = 0

    var isEmpty: Bool { filed == 0 && waiting == 0 && stopped == 0 && notes == 0 }

    mutating func add(filed: Int = 0, waiting: Int = 0, stopped: Int = 0, notes: Int = 0) {
        self.filed += filed
        self.waiting += waiting
        self.stopped += stopped
        self.notes += notes
    }

    /// One sentence for each thing that happened, or nil when nothing did.
    var body: String? {
        var parts: [String] = []
        if filed > 0 { parts.append(String(format: LuskoToolWords.text("Filed %@."), "\(FilerBenchLook.plural(filed, "file"))")) }
        if notes > 0 { parts.append(String(format: LuskoToolWords.text("Made %@ in the sync server."), "\(FilerBenchLook.plural(notes, "note"))")) }
        if waiting > 0 { parts.append(String(format: waiting == 1 ? LuskoToolWords.text("%@ waits in Inbox.") : LuskoToolWords.text("%@ wait in Inbox."), FilerBenchLook.plural(waiting, "file"))) }
        if stopped > 0 { parts.append(stopped == 1 ? LuskoToolWords.text("A folder stopped at its hourly limit.") : String(format: LuskoToolWords.text("%@ folders stopped at their hourly limit."), "\(stopped.formatted())")) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
