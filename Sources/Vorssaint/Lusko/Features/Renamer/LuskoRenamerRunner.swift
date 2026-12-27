// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer, the run: carries out a plan's renames and undoes them. Foundation-only; the disk is reached through
// `LuskoRenamerFileSystem`, so tests drive it on real temp folders and can make a move fail half way.
//
// The guarantees, each pinned by a test on real files:
//   * NEVER OVERWRITES. The real move is `renamex_np(RENAME_EXCL)`, which refuses atomically if the target
//     exists. Before each group of renames the targets are checked again (the disk may have changed since the
//     preview) and the group is refused untouched if one is taken by something that is not leaving.
//   * CHAINS AND SWAPS (a to b, b to a; a to b, b to c). Every rename that is blocked by another one, and every
//     case-only rename (a.txt to A.txt, which is one file on a case-insensitive volume), goes through a
//     temporary name in its own folder: out of the way first, then into place.
//   * ALL OR NOTHING. Every step that succeeded is journalled. If a step fails, the journal is walked backwards
//     and every step undone; the outcome says what failed, whether everything is back, and what could not be
//     put back.
//   * UNDO restores the exact original names, as another run with the moves reversed, with the same checks.

import Foundation

struct LuskoRenamerRecord: Codable, Equatable {
    var date: Date
    /// The renames of the batch as they were made, group by group. Undo walks them in reverse.
    var levels: [[LuskoRenamerMove]]

    var count: Int { levels.reduce(0) { $0 + $1.count } }
}

struct LuskoRenamerFailure: Equatable {
    let message: String
    /// True when every step that had been made is undone.
    let rolledBack: Bool
    /// Steps that could not be put back: the item is now at `from`, and belongs at `to`.
    let stuck: [LuskoRenamerMove]
    /// Why, without any file name, for the app log.
    let cause: String

    var logLine: String {
        "\(cause) " + (rolledBack ? "No names are left changed." : "\(stuck.count) item(s) could not be put back.")
    }
}

enum LuskoRenamerOutcome: Equatable {
    case done(LuskoRenamerRecord)
    case failed(LuskoRenamerFailure)
}

enum LuskoRenamerRunner {
    /// Runs the plan. A plan that cannot run is refused before anything is touched.
    static func run(_ plan: LuskoRenamerPlan, fileSystem: LuskoRenamerFileSystem, now: Date = Date(),
                    tempName: () -> String = defaultTempName) -> LuskoRenamerOutcome {
        guard plan.canRun else {
            return .failed(LuskoRenamerFailure(message: LuskoToolWords.text("The preview has problems, so nothing was renamed."),
                                               rolledBack: true, stuck: [],
                                               cause: "The preview had problems."))
        }
        return run(levels: plan.levels, fileSystem: fileSystem, now: now, tempName: tempName)
    }

    /// Reverses a batch.
    static func undo(_ record: LuskoRenamerRecord, fileSystem: LuskoRenamerFileSystem, now: Date = Date(),
                     tempName: () -> String = defaultTempName) -> LuskoRenamerOutcome {
        let reversed = record.levels.reversed().map { level in
            level.map { LuskoRenamerMove(from: $0.to, to: $0.from) }
        }
        return run(levels: reversed, fileSystem: fileSystem, now: now, tempName: tempName)
    }

    static func defaultTempName() -> String { ".lusko-rename-\(UUID().uuidString)" }

    // MARK: Core

    private struct Step { let from: String; let to: String }
    /// `message` names the items, for the window; `cause` does not, for the log.
    private struct Problem { let message: String; let cause: String }

    private static func run(levels: [[LuskoRenamerMove]], fileSystem fs: LuskoRenamerFileSystem, now: Date,
                            tempName: () -> String) -> LuskoRenamerOutcome {
        var journal: [Step] = []
        for level in levels where !level.isEmpty {
            if let refusal = refusal(for: level, fs: fs) {
                return rollBack(journal, because: refusal, fs: fs)
            }
            if let failure = apply(level, fs: fs, journal: &journal, tempName: tempName) {
                return rollBack(journal, because: failure, fs: fs)
            }
        }
        return .done(LuskoRenamerRecord(date: now, levels: levels))
    }

    /// Why this group cannot be done now, or nil. Touches nothing.
    private static func refusal(for level: [LuskoRenamerMove], fs: LuskoRenamerFileSystem) -> Problem? {
        var seenSources: Set<String> = []
        var seenTargets: Set<String> = []
        var leaving: Set<LuskoRenamerFileID> = []
        for move in level {
            guard let id = fs.fileID(atPath: move.from) else {
                return Problem(message: String(format: LuskoToolWords.text("%@ is no longer there."), name(move.from)), cause: "An item was no longer there.")
            }
            if !seenSources.insert(move.from).inserted { return Problem(message: String(format: LuskoToolWords.text("%@ is listed twice."), name(move.from)), cause: "An item was listed twice.") }
            leaving.insert(id)
        }
        for move in level {
            let targetKey = LuskoRenamerPlanner.key(parent(move.to)) + "\u{0}" + LuskoRenamerPlanner.key(name(move.to))
            if !seenTargets.insert(targetKey).inserted {
                return Problem(message: String(format: LuskoToolWords.text("Two items would both be named %@."), name(move.to)), cause: "Two items would have had the same name.")
            }
            if let other = fs.fileID(atPath: move.to), other != fs.fileID(atPath: move.from), !leaving.contains(other) {
                return Problem(message: String(format: LuskoToolWords.text("%@ already exists, and nothing is replaced."), name(move.to)), cause: "A new name was already taken.")
            }
        }
        return nil
    }

    /// Makes one group of renames. Returns the failure message, or nil when all went through.
    private static func apply(_ level: [LuskoRenamerMove], fs: LuskoRenamerFileSystem, journal: inout [Step],
                              tempName: () -> String) -> Problem? {
        let sources = Set(level.map { pathKey($0.from) })
        let targets = Set(level.map { pathKey($0.to) })
        var direct: [LuskoRenamerMove] = []
        var viaTemp: [(move: LuskoRenamerMove, temp: String)] = []
        for move in level {
            let blocked = sources.contains(pathKey(move.to)) || targets.contains(pathKey(move.from))
            let sameFile = fs.fileID(atPath: move.to).map { $0 == fs.fileID(atPath: move.from) } ?? false
            if blocked || sameFile {
                viaTemp.append((move, (parent(move.from) as NSString).appendingPathComponent(tempName())))
            } else {
                direct.append(move)
            }
        }

        func step(_ from: String, _ to: String) -> Problem? {
            do {
                try fs.move(from: from, to: to)
                journal.append(Step(from: from, to: to))
                return nil
            } catch {
                // A system error code's own words name no file; other descriptions can quote one.
                let cause = (error as? LuskoRenamerFSError)?.text ?? "\((error as NSError).domain) \((error as NSError).code)"
                return Problem(message: String(format: LuskoToolWords.text("Could not rename %@ to %@: %@"), name(from), name(to), describe(error)),
                               cause: "A rename failed: \(cause).")
            }
        }

        for entry in viaTemp { if let f = step(entry.move.from, entry.temp) { return f } }
        for move in direct { if let f = step(move.from, move.to) { return f } }
        for entry in viaTemp { if let f = step(entry.temp, entry.move.to) { return f } }
        return nil
    }

    private static func rollBack(_ journal: [Step], because problem: Problem, fs: LuskoRenamerFileSystem)
        -> LuskoRenamerOutcome {
        var stuck: [LuskoRenamerMove] = []
        for step in journal.reversed() {
            do {
                try fs.move(from: step.to, to: step.from)
            } catch {
                stuck.append(LuskoRenamerMove(from: step.to, to: step.from))
            }
        }
        let reason = problem.message
        let message = journal.isEmpty ? String(format: LuskoToolWords.text("%@ Nothing was renamed."), reason)
            : stuck.isEmpty
            ? String(format: LuskoToolWords.text("%@ Everything was put back as it was."), reason)
            : String(format: LuskoToolWords.text("%@ Putting things back failed for %@ item(s); they are listed so you can fix them."), reason, "\(stuck.count)")
        return .failed(LuskoRenamerFailure(message: message, rolledBack: stuck.isEmpty, stuck: stuck, cause: problem.cause))
    }

    // MARK: Paths

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    private static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    private static func pathKey(_ path: String) -> String {
        LuskoRenamerPlanner.key(parent(path)) + "\u{0}" + LuskoRenamerPlanner.key(name(path))
    }
    private static func describe(_ error: Error) -> String {
        (error as? LuskoRenamerFSError)?.text ?? error.localizedDescription
    }
}

struct LuskoRenamerFSError: Error, Equatable {
    let code: Int32
    var text: String { String(cString: strerror(code)) }
}

/// The real disk. Moves with `renamex_np(RENAME_EXCL)`, which fails with EEXIST instead of replacing; on a
/// volume that does not support it, it checks first and then renames.
struct LuskoRenamerDisk: LuskoRenamerFileSystem {
    init() {}

    func fileID(atPath path: String) -> LuskoRenamerFileID? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return LuskoRenamerFileID(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }

    func move(from: String, to: String) throws {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        guard code == ENOTSUP || code == EINVAL else { throw LuskoRenamerFSError(code: code) }
        var info = stat()
        if lstat(to, &info) == 0 { throw LuskoRenamerFSError(code: EEXIST) }
        if rename(from, to) != 0 { throw LuskoRenamerFSError(code: errno) }
    }
}
