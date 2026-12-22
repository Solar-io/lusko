// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What a folder's Auto switch says (docs/lusko/WPN-FILER-REBUILD.md §0.7, Slice 6). PURE and TEST-LINKED: Foundation only. Words over values Swift already holds; the gate that decides what
// moves is `FilerAutoGate`, and nothing here is read by it.

import Foundation

/// Where a folder's Auto stands. A folder at its hourly limit outranks a prompt that has moved on: nothing runs until it is resumed.
enum FilerAutoStanding: Equatable, Sendable {
    case off
    case on(version: Int?)
    case behind(pinned: Int, latest: Int)
    case stopped(limit: Int)

    var isOn: Bool { self != .off }

    static func of(mode: FilerFolderMode, stopped: Bool, pinned: Int?, latest: Int?, limit: Int) -> FilerAutoStanding {
        guard mode == .auto else { return .off }
        if stopped { return .stopped(limit: limit) }
        if let pinned, let latest, latest > pinned { return .behind(pinned: pinned, latest: latest) }
        return .on(version: pinned)
    }
}

enum FilerAutoLook {
    /// `moves` or `copies`, as the template says: "copied" in a sentence.
    static func past(_ mode: String) -> String { mode == "moves" ? LuskoToolWords.text("moved") : LuskoToolWords.text("copied") }

    private static func places(_ names: [String]) -> String {
        switch names.count {
        case 0: return LuskoToolWords.text("its place")
        case 1: return names[0]
        default: return String(format: LuskoToolWords.text("%@ and %@"), "\(names[0])", "\(FilerBenchLook.plural(names.count - 1, "other place"))")
        }
    }

    /// The line beside the switch.
    static func line(_ standing: FilerAutoStanding, mode: String, places names: [String]) -> String {
        switch standing {
        case .off: return LuskoToolWords.text("Off. New files wait in Inbox.")
        case .on(let version):
            let prompt = version.map { String(format: LuskoToolWords.text(", with prompt version %@"), "\($0)") } ?? ""
            return String(format: LuskoToolWords.text("New files are %@ into %@ on their own%@."), "\(past(mode))", "\(places(names))", "\(prompt)")
        case .behind(let pinned, _): return String(format: LuskoToolWords.text("New files are %@ into %@ on their own, with prompt version %@."), "\(past(mode))", "\(places(names))", "\(pinned)")
        case .stopped: return LuskoToolWords.text("New files wait in Inbox.")
        }
    }

    /// The band under the switch, when Auto needs a person.
    static func band(_ standing: FilerAutoStanding) -> String? {
        switch standing {
        case .off, .on: return nil
        case .behind(let pinned, let latest): return String(format: LuskoToolWords.text("The prompt is at version %@. This folder keeps running version %@ until you update it."), "\(latest)", "\(pinned)")
        case .stopped(let limit): return String(format: LuskoToolWords.text("Auto stopped at this folder’s limit of %@ files an hour."), "\(limit.formatted())")
        }
    }

    /// The limit counts the last hour, and Resume does not empty it: a new file stops the folder again until the hour has room.
    static var resumeHelp: String { LuskoToolWords.text("Auto carries on with files that arrive from now on, once the last hour has room. Files already in Inbox stay there for you.") }
    static var updateHelp: String { LuskoToolWords.text("Auto uses the newest prompt from now on. Files already filed stay where they are.") }

    /// "12 of 100 this hour", once it has moved something.
    static func hourly(moved: Int, limit: Int) -> String? { moved > 0 ? String(format: LuskoToolWords.text("%@ of %@ this hour"), "\(moved.formatted())", "\(limit.formatted())") : nil }

    /// The sheet's first sentence, in the words of what will happen.
    static func sentence(folder: String, mode: String, places names: [String], perHour: Int) -> String {
        String(format: LuskoToolWords.text("New files in %@ will be %@ into %@ without asking, up to %@ an hour."), "\(folder)", "\(past(mode))", "\(places(names))", "\(perHour.formatted())")
    }

    static func promptWords(_ version: Int?) -> String { version.map { String(format: LuskoToolWords.text("Version %@"), "\($0)") } ?? LuskoToolWords.text("The latest version") }

    /// What still waits for a person, as the gate has it. A synced note waits unless the template's `autoNotes` is on. Trash always does.
    static func waits(makesNotes: Bool, autoNotes: Bool) -> [String] {
        var lines = [LuskoToolWords.text("Files Filer could only read by name."), LuskoToolWords.text("Files it left for you, or had trouble with.")]
        if makesNotes, !autoNotes { lines.append(LuskoToolWords.text("Files that would make a synced note.")) }
        lines.append(LuskoToolWords.text("Anything that needs a person. Trash always does."))
        return lines
    }

    /// The fact in the sheet when notes go without asking, or nil.
    static func notes(makesNotes: Bool, autoNotes: Bool) -> (text: String, note: String)? {
        makesNotes && autoNotes ? (LuskoToolWords.text("Made without asking"), LuskoToolWords.text("Undo Run archives them in the sync server.")) : nil
    }
}
