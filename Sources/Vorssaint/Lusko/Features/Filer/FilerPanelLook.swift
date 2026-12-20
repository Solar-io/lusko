// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Filer says outside its window: the menu bar panel (docs/lusko/filer-design/Panel.dc.html) and notifications (docs/lusko/WPN-FILER-REBUILD.md Slice 6). PURE and TEST-LINKED:
// Foundation only. A notification is COUNTS ONLY: `FilerNoticeTally` holds integers and nothing else, so no file or folder name can reach one.

import Foundation

enum FilerPanelLook {
    /// The line beside Pause.
    static func status(folders: Int, paused: Bool, problem: String?) -> String {
        if problem != nil { return "Needs a look" }
        if paused { return "Paused" }
        return folders == 0 ? "No folders yet" : "Watching \(FilerBenchLook.plural(folders, "folder"))"
    }

    /// What the drop target says while Filer is at work, or nil when it is free to say "Drop files here".
    static func busy(_ status: FilerReadStatus) -> String? {
        switch status {
        case .reading(let left) where left > 0: return "Reading \(FilerBenchLook.plural(left, "file"))"
        case .deciding(let left) where left > 0: return "Choosing places for \(FilerBenchLook.plural(left, "file"))"
        default: return nil
        }
    }

    static func review(_ count: Int) -> String { count == 0 ? "Nothing to review" : "\(count.formatted()) to review" }

    static func needLook(_ count: Int) -> String? { count == 0 ? nil : "\(count.formatted()) need\(count == 1 ? "s" : "") a look" }

    static func stopped(_ name: String) -> String { "\(name) stopped at its hourly limit" }

    static func when(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let format = RelativeDateTimeFormatter()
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
        if filed > 0 { parts.append("Filed \(FilerBenchLook.plural(filed, "file")).") }
        if notes > 0 { parts.append("Made \(FilerBenchLook.plural(notes, "note")) in the sync server.") }
        if waiting > 0 { parts.append("\(FilerBenchLook.plural(waiting, "file")) \(waiting == 1 ? "waits" : "wait") in Inbox.") }
        if stopped > 0 { parts.append(stopped == 1 ? "A folder stopped at its hourly limit." : "\(stopped.formatted()) folders stopped at their hourly limit.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
