// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed, files: what a from-folder holds, where a file that left it went, and the move rules made from that.
// TEST-LINKED, run against real scratch folders.
//
// A file is followed by its inode: only the from-folders are watched, and `fsgetpath` says where a file that left
// one is now. A move to another volume is a copy and is not seen.

import Darwin
import Foundation

/// "PDF files in Downloads go to Taxes", with a word their names share when there is one.
struct LuskoNoticedMove: Codable, Equatable {
    var from: String
    var to: String
    /// Lower case, without the dot.
    var ext: String
    var word: String?

    func matches(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == ext
            && (word.map { LuskoNoticedFiles.words(name).contains($0) } ?? true)
    }
}

struct LuskoNoticedMoveRule: Codable, Equatable, Identifiable {
    var id: String
    var move: LuskoNoticedMove
    /// Off: Lusko asks each time. Only a rule with a shared word can be switched on.
    var auto = false
    var created: Date
    /// Files the rule leaves alone from now on: there when it was made, or already offered, moved or put back.
    var handled: Set<UInt64>
    /// The names handled files had at the last look: an app saving one swaps in a new file under the same name.
    var names: [String: UInt64]?
}

enum LuskoNoticedMoveProblem: String, Codable {
    case taken, noFolder, failed, changed
}

/// A file a rule asks about, or could not move.
struct LuskoNoticedWaiting: Codable, Equatable, Identifiable {
    var id: String
    var ruleID: String
    var path: String
    var inode: UInt64
    var to: String
    var problem: LuskoNoticedMoveProblem?
    var unannounced = true
}

/// A move Lusko made. `op` is Filer's journal entry, so Undo is decided the same way.
struct LuskoNoticedMoved: Codable, Equatable, Identifiable {
    var id: String
    var op: LuskoRuleJournalOp
    var at: Date
    var problem: LuskoNoticedMoveProblem?
}

struct LuskoNoticedRuleBook: Codable, Equatable {
    static let maxMoved = 100

    var rules: [LuskoNoticedMoveRule] = []
    var waiting: [LuskoNoticedWaiting] = []
    var moved: [LuskoNoticedMoved] = []
}

struct LuskoNoticedMoveError: Error, Equatable {
    var problem: LuskoNoticedMoveProblem
}

enum LuskoNoticedFiles {
    struct Item: Equatable {
        var path: String
        var inode: UInt64
    }

    private static let plainWords: Set<String> = ["copy", "final", "new", "the", "and", "for", "von", "und", "kopie"]

    /// The words of a file's name, without its extension and numbers.
    static func words(_ name: String) -> Set<String> {
        let stem = (name as NSString).deletingPathExtension.lowercased()
        return Set(stem.split { !$0.isLetter }.map(String.init).filter { $0.count >= 3 && !plainWords.contains($0) })
    }

    /// The path with every link resolved, or as given when nothing is there.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func lstatInfo(_ path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }

    static func exists(_ path: String) -> Bool { lstatInfo(path) != nil }

    static func isFolder(_ path: String) -> Bool { lstatInfo(path).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false }

    static func inode(_ path: String) -> UInt64? { lstatInfo(path).map { UInt64($0.st_ino) } }

    private static func isFile(_ path: String) -> Bool { lstatInfo(path).map { $0.st_mode & S_IFMT == S_IFREG } ?? false }

    /// The finished, visible, ordinary files directly in `folder`, by inode. Nil when the folder cannot be read.
    static func list(_ folder: String) -> [UInt64: Item]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return nil }
        var found: [UInt64: Item] = [:]
        for name in names where !name.hasPrefix(".") && !LuskoRuleSafety.isIncomplete(fullName: name) {
            let path = folder + "/" + name
            guard isFile(path), let inode = inode(path) else { continue }
            found[inode] = Item(path: path, inode: inode)
        }
        return found
    }

    /// Where the file with this inode on the volume of `folder` is now.
    static func locate(_ inode: UInt64, volumeOf folder: String) -> String? {
        var volume = statfs()
        guard statfs(folder, &volume) == 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var fsid = volume.f_fsid
        guard fsgetpath(&buffer, buffer.count, &fsid, inode) > 0 else { return nil }
        let path = String(cString: buffer)
        let data = "/System/Volumes/Data"
        return realPath(path.hasPrefix(data + "/") ? String(path.dropFirst(data.count)) : path)
    }

    /// A folder a person files things into: inside their home, not hidden, not a system or app folder.
    static func isDestination(_ folder: String, home: String) -> Bool {
        let home = realPath(home)
        guard folder == home || folder.hasPrefix(home + "/"),
              !folder.dropFirst(home.count).split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return false }
        return LuskoRuleSafety.refusedReason(forFolder: folder, home: home) == nil
    }

    /// The files that were in `folder` last time and are now in another folder.
    static func departures(_ folder: String, before: [UInt64: Item], now: [UInt64: Item], home: String) -> [(from: Item, to: String)] {
        before.values.compactMap { item -> (from: Item, to: String)? in
            // Something else at the old name is an app saving over the file, not a move.
            guard now[item.inode] == nil, !exists(item.path), let path = locate(item.inode, volumeOf: folder),
                  isFile(path) else { return nil }
            let destination = (path as NSString).deletingLastPathComponent
            guard destination != folder, isDestination(destination, home: home) else { return nil }
            return (item, path)
        }.sorted { $0.from.path < $1.from.path }
    }

    /// Moves one file into `folder` under its own name. Never onto something that is there, never making the folder.
    static func move(_ path: String, into folder: String) -> Result<LuskoRuleJournalOp, LuskoNoticedMoveError> {
        guard isFolder(folder) else { return .failure(.init(problem: .noFolder)) }
        let destination = folder + "/" + (path as NSString).lastPathComponent
        guard !exists(destination) else { return .failure(.init(problem: .taken)) }
        do {
            // Refuses an existing destination itself, so a file that arrives in between is not replaced.
            try FileManager.default.moveItem(atPath: path, toPath: destination)
        } catch {
            return .failure(.init(problem: exists(destination) ? .taken : .failed))
        }
        return .success(LuskoRuleJournalOp(kind: .move, from: path, to: destination, fileKey: LuskoRuleLiveProbe().fileKey(destination)))
    }

    /// Puts a moved file back, only if it is still the file that was moved and its old name is free.
    static func undo(_ op: LuskoRuleJournalOp) -> LuskoNoticedMoveProblem? {
        guard case .perform(.move(let from, let to)) = LuskoRuleUndo.decide(op, probe: LuskoRuleLiveProbe()) else {
            return op.from.map(exists) == true ? .taken : .changed
        }
        do {
            try FileManager.default.moveItem(atPath: from, toPath: to)
            return nil
        } catch {
            return exists(to) ? .taken : .failed
        }
    }
}
