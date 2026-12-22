// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer, the plan: the preview. Takes the items and the rules and says, for every item, its new name and every
// reason that name cannot be used. The run is blocked while any item has a reason (`canRun`), so a preview with
// a red row can never be applied.
//
// A name is refused when it is empty or only spaces, is "." or "..", holds "/" or ":" (or a NUL), is longer than
// 255 UTF-8 bytes, matches another name in the same folder of the batch (compared without case and ignoring how
// an accent is spelled, because a case-insensitive volume would treat them as one), or is already taken on disk
// by something that is not part of the batch. A name that is taken by an item the batch is renaming away is fine:
// that is a chain or a swap, and `LuskoRenamerRunner` does it through temporary names. A case-only change (a.txt
// to A.txt) is fine too: on a case-insensitive volume the "other file" is the same file, which the file
// identity shows.

import Foundation

struct LuskoRenamerFileID: Hashable {
    let device: Int64
    let inode: UInt64
}

/// The few disk questions and the one disk change the renamer needs. A protocol so a test can make a move fail
/// half way; `LuskoRenamerDisk` is the real one.
protocol LuskoRenamerFileSystem {
    /// The identity of what is at `path` without following a symlink, or nil when nothing is there.
    func fileID(atPath path: String) -> LuskoRenamerFileID?
    /// Moves `from` to `to` and never replaces anything that is already at `to`.
    func move(from: String, to: String) throws
}

enum LuskoRenamerProblem: Equatable {
    case emptyName
    case dotName
    case badCharacter(String)
    case tooLong(Int)
    /// Another item in this batch ends up with the same name in the same folder.
    case duplicateInBatch
    /// Something that is not being renamed already has this name.
    case alreadyExists
    /// The item is no longer on disk.
    case missing

    static let maxNameBytes = 255

    var text: String {
        switch self {
        case .emptyName: return LuskoToolWords.text("The name would be empty")
        case .dotName: return LuskoToolWords.text("The name would be \".\" or \"..\"")
        case .badCharacter(let c): return c == "\0" ? LuskoToolWords.text("A name cannot contain a null character") : String(format: LuskoToolWords.text("A name cannot contain \"%@\""), String(c))
        case .tooLong(let n): return String(format: LuskoToolWords.text("The name is %@ bytes; the limit is %@"), "\(n)", "\(Self.maxNameBytes)")
        case .duplicateInBatch: return LuskoToolWords.text("Another item gets the same name")
        case .alreadyExists: return LuskoToolWords.text("A different item with this name already exists")
        case .missing: return LuskoToolWords.text("The item is no longer there")
        }
    }
}

struct LuskoRenamerEntry: Equatable {
    let item: LuskoRenamerItem
    let newName: String
    let problems: [LuskoRenamerProblem]

    var changed: Bool { newName != item.name }
    var newPath: String { (item.parent as NSString).appendingPathComponent(newName) }
}

struct LuskoRenamerMove: Codable, Equatable {
    let from: String
    let to: String
}

struct LuskoRenamerPlan: Equatable {
    let entries: [LuskoRenamerEntry]
    /// Set when the find pattern is not a valid expression. No names are proposed then.
    let ruleError: String?

    var changedCount: Int { entries.filter(\.changed).count }
    var problemCount: Int { entries.filter { !$0.problems.isEmpty }.count }

    /// Only a plan with at least one change, no problem on any row and no rule error may run.
    var canRun: Bool { ruleError == nil && problemCount == 0 && changedCount > 0 }

    /// The renames to make, grouped so that an item inside a renamed folder moves before its folder does.
    /// Deepest paths come first; each group is one simultaneous set.
    var levels: [[LuskoRenamerMove]] {
        let moves = entries.filter(\.changed).map { (depth: $0.item.path.split(separator: "/").count,
                                                      move: LuskoRenamerMove(from: $0.item.path, to: $0.newPath)) }
        let depths = Set(moves.map(\.depth)).sorted(by: >)
        return depths.map { depth in moves.filter { $0.depth == depth }.map(\.move) }
    }
}

enum LuskoRenamerPlanner {
    /// The comparison key for "same name in the same folder" on any volume: no case, one spelling of accents.
    static func key(_ name: String) -> String {
        name.decomposedStringWithCanonicalMapping.lowercased()
    }

    static func problems(forName name: String) -> [LuskoRenamerProblem] {
        var out: [LuskoRenamerProblem] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.emptyName) }
        if name == "." || name == ".." { out.append(.dotName) }
        for bad in ["/", ":", "\0"] where name.contains(bad) { out.append(.badCharacter(bad)) }
        let bytes = name.utf8.count
        if bytes > LuskoRenamerProblem.maxNameBytes { out.append(.tooLong(bytes)) }
        return out
    }

    static func make(items: [LuskoRenamerItem], rules: LuskoRenamerRules, now: Date = Date(),
                     timeZone: TimeZone = .current, fileSystem: LuskoRenamerFileSystem) -> LuskoRenamerPlan {
        let names: [String]
        do {
            names = try LuskoRenamerNamer.names(for: items, rules: rules, now: now, timeZone: timeZone)
        } catch let LuskoRenamerError.badPattern(message) {
            return LuskoRenamerPlan(
                entries: items.map { LuskoRenamerEntry(item: $0, newName: $0.name, problems: []) },
                ruleError: message)
        } catch {
            return LuskoRenamerPlan(
                entries: items.map { LuskoRenamerEntry(item: $0, newName: $0.name, problems: []) },
                ruleError: "\(error)")
        }

        // Who has which name in which folder, over every item (a renamed one by its new name).
        var holders: [String: Int] = [:]
        for (index, item) in items.enumerated() {
            holders[item.parent + "\u{0}" + key(names[index]), default: 0] += 1
        }

        // The identity of every item that is being renamed away, so a name it vacates counts as free.
        var vacating: Set<LuskoRenamerFileID> = []
        var sourceIDs: [LuskoRenamerFileID?] = []
        for (index, item) in items.enumerated() {
            let id = fileSystem.fileID(atPath: item.path)
            sourceIDs.append(id)
            if let id, names[index] != item.name { vacating.insert(id) }
        }

        var entries: [LuskoRenamerEntry] = []
        for (index, item) in items.enumerated() {
            let name = names[index]
            var problems: [LuskoRenamerProblem] = []
            if sourceIDs[index] == nil { problems.append(.missing) }
            if name != item.name {
                problems += self.problems(forName: name)
                if holders[item.parent + "\u{0}" + key(name), default: 0] > 1 { problems.append(.duplicateInBatch) }
                // Only a clean name is worth looking up on disk.
                if problems.isEmpty || problems == [.missing] {
                    let destination = (item.parent as NSString).appendingPathComponent(name)
                    if let other = fileSystem.fileID(atPath: destination),
                       other != sourceIDs[index], !vacating.contains(other) {
                        problems.append(.alreadyExists)
                    }
                }
            }
            entries.append(LuskoRenamerEntry(item: item, newName: name, problems: problems))
        }
        return LuskoRenamerPlan(entries: entries, ruleError: nil)
    }
}
