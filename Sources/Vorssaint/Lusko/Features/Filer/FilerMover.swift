// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The mover (docs/lusko/WPN-FILER-REBUILD.md §0.2, Slice 5). TEST-LINKED: Foundation and CryptoKit, run against real scratch folders.
//
// This is the ONLY code in Filer that changes a file, and it takes a `FilerGrant` to do it: a person's approval or a folder's auto grant. The AI proposes rows; nothing
// in a reply can make a grant. What it can do is move a file or copy it. It cannot delete anything: there is no erasing call in this file (a test scans for them), the
// only way a file leaves a place is Undo, which puts it back or sends a copy Filer made to the Trash.
//
// Before anything is touched, in this order:
//   1. the destination is checked as text (`FilerPlanner`): a plain folder and name, inside the place, nothing on the way a link, nothing already there
//   2. the source is the file that was planned: same identity (device and inode), same size and time, and, where a SHA-256 was kept and the file is not over the limit,
//      the same bytes
//   3. missing folders are made one at a time, each noted for the journal, never by a path walk that could follow a link
//   4. the move or copy is made; FileManager refuses an existing destination, and so does the explicit check before it
//   5. the result is verified: a copy must hold the same bytes and leave the source as it was
// A file that fails any step is left where it was, and the answer says why in plain words.

import CryptoKit
import Darwin
import Foundation

enum FilerOp: String, Codable, Sendable { case move, copy }

/// What is to be done to one file, as values Swift worked out. Nothing in a reply is in here except the folder and the name, and both are checked again.
struct FilerMoveRequest: Codable, Equatable, Sendable {
    var fileID: Int64
    var fromPath: String
    /// `FilerDiscovery`'s identity of the file when it was planned: device and inode.
    var fileKey: String
    /// `FilerExtractor.hash`: size and modification time when planned.
    var forHash: String
    /// SHA-256 of the bytes when it was read, if it was kept.
    var contentSHA: String?
    /// The place's absolute, real path.
    var placePath: String
    /// The folder inside the place, relative; empty is the place itself.
    var folder: String
    var name: String
    var op: FilerOp
    /// Files over this many bytes are checked by identity, size and time only.
    var shaLimit: Int64 = 2_147_483_648

    var destination: String { (folder.isEmpty ? placePath : placePath + "/" + folder) + "/" + name }
}

enum FilerRefusal: Error, Equatable, Sendable {
    /// Plain words for the row, and nothing else.
    case words(String)
    var text: String { switch self { case .words(let words): return words } }
}

struct FilerMovePlan: Equatable, Sendable {
    var request: FilerMoveRequest
    var directory: String
    var destination: String
    /// Folders to make, absolute, shallowest first.
    var createFolders: [String]
}

enum FilerPlanner {
    static var notAllowed: String { LuskoToolWords.text("This destination is not allowed, so the file was not moved.") }
    static var linkOnTheWay: String { LuskoToolWords.text("A link sits on the way to that folder, so the file was not moved.") }
    static var placeGone: String { LuskoToolWords.text("The output folder is not there, or is a link, so the file was not moved.") }
    static var nameTaken: String { LuskoToolWords.text("A file with this name is already there, so nothing was moved onto it.") }
    static var alreadyThere: String { LuskoToolWords.text("The file is already there.") }
    static var sourceGone: String { LuskoToolWords.text("The file is no longer where Filer saw it.") }

    private static func lstatMode(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    /// The destination as text, and then against the disk. `lstat` everywhere: a link is a refusal, never a thing to follow.
    static func plan(_ request: FilerMoveRequest) -> Result<FilerMovePlan, FilerRefusal> {
        guard lstatMode(request.placePath) == S_IFDIR else { return .failure(.words(placeGone)) }
        let original = (request.fromPath as NSString).lastPathComponent
        guard case .success(let parts) = FilerRelativePath.components(of: request.folder),
              case .success = FilerRelativePath.fileName(request.name, original: original),
              case .success(let found) = FilerRelativePath.destination(place: FilerPlace(key: "", path: request.placePath), folder: parts, name: request.name) else {
            return .failure(.words(notAllowed))
        }
        // Every folder on the way that already exists must be a real folder. The rest are made later, one at a time.
        var current = request.placePath
        var missing: [String] = []
        for part in parts {
            current += "/" + part
            switch lstatMode(current) {
            case S_IFDIR?: if !missing.isEmpty { return .failure(.words(notAllowed)) }
            case nil: missing.append(current)
            default: return .failure(.words(linkOnTheWay))
            }
        }
        // The deepest folder that exists must really be inside the place once every link in its own path is resolved.
        let existing = missing.isEmpty ? found.directory : (missing[0] as NSString).deletingLastPathComponent
        guard FilerRelativePath.contains(place: FilerDiscovery.realPath(request.placePath), path: FilerDiscovery.realPath(existing)) else { return .failure(.words(linkOnTheWay)) }
        guard lstatMode(request.fromPath) == S_IFREG else { return .failure(.words(sourceGone)) }
        if request.fromPath == found.path { return .failure(.words(alreadyThere)) }
        if lstatMode(found.path) != nil {
            // A rename that only changes case is the same file on a case-insensitive volume. Anything else is somebody else's file.
            guard sameFile(request.fromPath, found.path), request.fromPath.lowercased() == found.path.lowercased(), request.fromPath != found.path else { return .failure(.words(nameTaken)) }
        }
        return .success(FilerMovePlan(request: request, directory: found.directory, destination: found.path, createFolders: missing))
    }

    static func isRegularFile(_ path: String) -> Bool { lstatMode(path) == S_IFREG }

    static func sameFile(_ a: String, _ b: String) -> Bool {
        var x = stat(), y = stat()
        return lstat(a, &x) == 0 && lstat(b, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }
}

struct FilerMoved: Equatable, Sendable {
    var op: LuskoRuleJournalOp
    var createdFolders: [String]
    var destination: String
    var sha: String?
}

enum FilerMoveOutcome: Equatable, Sendable {
    case moved(FilerMoved)
    /// Nothing was touched: the plain reason.
    case refused(String)
    /// Something went wrong after the file was touched or while trying; the words say where the file is.
    case failed(String)
}

/// What the applier asks to carry out one request. `FilerMover` is the real one; a test can stand in a stub to cut a run short.
protocol FilerMoving: Sendable {
    func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome
    /// Sends one file to the Trash. It takes a `PersonApproval` and nothing else: a folder's Auto grant cannot be passed, so no automatic run can reach this (Slice 9).
    func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome
}

extension FilerMoving {
    /// A stand-in mover that does not know about the Trash refuses.
    func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome { .refused(LuskoToolWords.text("This mover cannot send files to the Trash.")) }
}

final class FilerMover: FilerMoving, @unchecked Sendable {
    private let probe = LuskoRuleLiveProbe()
    private let fm = FileManager.default

    init() {}

    static var changedWords: String { LuskoToolWords.text("The file changed since Filer read it, so it was not moved.") }
    static var contentWords: String { LuskoToolWords.text("The contents changed since Filer read it, so it was not moved.") }
    static var cloudWords: String { LuskoToolWords.text("The file is in iCloud and not on this Mac, so it was not moved.") }

    /// Carries out one request. The grant is the permission; it is not looked at again, because it cannot exist unless a person or the gate made it.
    func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome {
        _ = grant
        let plan: FilerMovePlan
        switch FilerPlanner.plan(request) {
        case .success(let found): plan = found
        case .failure(let why): return .refused(why.text)
        }
        // The file must be the one that was planned.
        guard let facts = FilerDiscovery.facts(forPath: request.fromPath) else { return .refused(FilerPlanner.sourceGone) }
        if facts.dataless { return .refused(Self.cloudWords) }
        guard facts.fileKey == request.fileKey, FilerExtractor.hash(size: facts.size, modified: facts.modified) == request.forHash else { return .refused(Self.changedWords) }
        var sha: String?
        if let kept = request.contentSHA, facts.size <= request.shaLimit {
            sha = FilerDeepExtractor.sha256(path: request.fromPath, size: facts.size, limit: request.shaLimit)
            guard sha == kept else { return .refused(Self.contentWords) }
        } else if facts.size <= request.shaLimit {
            sha = FilerDeepExtractor.sha256(path: request.fromPath, size: facts.size, limit: request.shaLimit)
        }

        // Folders, one at a time, each one noted.
        var created: [String] = []
        for folder in plan.createFolders {
            do {
                try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
                created.append(folder)
            } catch {
                return created.isEmpty ? .refused(LuskoToolWords.text("The folder could not be made, so the file was not moved.")) : .failed(String(format: LuskoToolWords.text("The folder could not be made. The file was not moved; %@ remain."), "\(FilerBenchLook.plural(created.count, "empty folder"))"))
            }
            // What was just made must be a plain folder.
            var info = stat()
            guard lstat(folder, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return .failed(LuskoToolWords.text("A folder changed while it was being made. The file was not moved.")) }
        }
        // The destination was checked by `FilerPlanner.plan` at the top of this call. If something took the name since, the system itself refuses to replace it.
        do {
            switch request.op {
            case .move: try fm.moveItem(atPath: request.fromPath, toPath: plan.destination)
            case .copy: try fm.copyItem(atPath: request.fromPath, toPath: plan.destination)
            }
        } catch {
            return .failed(String(format: request.op == .move ? LuskoToolWords.text("The file could not be moved: %@. It is still where it was.") : LuskoToolWords.text("The file could not be copied: %@. It is still where it was."), "\(error.localizedDescription)"))
        }
        // Verify.
        if let sha, let landed = FilerDeepExtractor.sha256(path: plan.destination, size: facts.size, limit: request.shaLimit), landed != sha {
            switch request.op {
            case .copy:
                try? fm.trashItem(at: URL(fileURLWithPath: plan.destination), resultingItemURL: nil)
                return .failed(LuskoToolWords.text("The copy did not match the original, so it was sent to the Trash. The original is untouched."))
            case .move:
                return .failed(String(format: LuskoToolWords.text("The file's contents differ after the move. Check %@ and %@."), "\(plan.destination)", "\(request.fromPath)"))
            }
        }
        if request.op == .copy {
            guard let after = FilerDiscovery.facts(forPath: request.fromPath), FilerExtractor.hash(size: after.size, modified: after.modified) == request.forHash else {
                return .failed(String(format: LuskoToolWords.text("The original changed while it was copied. The copy is at %@."), "\(plan.destination)"))
            }
        }
        let kind: LuskoRuleJournalOp.Kind = request.op == .move ? .move : .copy
        let op = LuskoRuleJournalOp(kind: kind, from: request.fromPath, to: plan.destination, fileKey: probe.fileKey(plan.destination))
        return .moved(FilerMoved(op: op, createdFolders: created, destination: plan.destination, sha: sha))
    }

    // MARK: Trash (Slice 9)

    static var inATrashWords: String { LuskoToolWords.text("The file is in a Trash already, so nothing was done.") }

    /// Sends one file to the Trash with the system's own call, which moves it and never erases it. The approval is the permission; like a grant, it is not looked at again.
    /// The same checks as a move come first: the file is the one that was listed (identity, size, time and, where kept, the bytes), not a link, and on this Mac. After it, the file
    /// must be in the Trash with the same bytes. A file that fails any step is left where it was.
    func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
        _ = approval
        guard FilerPlanner.isRegularFile(request.fromPath) else { return .refused(FilerPlanner.sourceGone) }
        guard !FilerTrashPolicy.isInATrash(request.fromPath) else { return .refused(Self.inATrashWords) }
        guard let facts = FilerDiscovery.facts(forPath: request.fromPath) else { return .refused(FilerPlanner.sourceGone) }
        if facts.dataless { return .refused(Self.cloudWords) }
        guard facts.fileKey == request.fileKey, FilerExtractor.hash(size: facts.size, modified: facts.modified) == request.forHash else { return .refused(Self.changedWords) }
        var sha: String?
        if facts.size <= request.shaLimit {
            sha = FilerDeepExtractor.sha256(path: request.fromPath, size: facts.size, limit: request.shaLimit)
            if let kept = request.contentSHA { guard sha == kept else { return .refused(Self.contentWords) } }
        }
        var landed: NSURL?
        do {
            try fm.trashItem(at: URL(fileURLWithPath: request.fromPath), resultingItemURL: &landed)
        } catch {
            return .failed(String(format: LuskoToolWords.text("The file could not be sent to the Trash: %@. It is still where it was."), "\(error.localizedDescription)"))
        }
        guard let trashed = (landed as URL?)?.path, FilerDiscovery.exists(trashed) else {
            return .failed(String(format: LuskoToolWords.text("The file was sent to the Trash, but Filer could not find it there. Look in the Trash for %@."), "\((request.fromPath as NSString).lastPathComponent)"))
        }
        if let sha, let after = FilerDeepExtractor.sha256(path: trashed, size: facts.size, limit: request.shaLimit), after != sha {
            return .failed(String(format: LuskoToolWords.text("The file's contents differ after it was sent to the Trash. Check %@."), "\(trashed)"))
        }
        let op = LuskoRuleJournalOp(kind: .trash, from: request.fromPath, to: trashed, fileKey: probe.fileKey(trashed))
        return .moved(FilerMoved(op: op, createdFolders: [], destination: trashed, sha: sha))
    }
}
