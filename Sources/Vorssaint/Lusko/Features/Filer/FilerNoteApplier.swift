// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Making a note, and putting it away again (docs/lusko/WPN-FILER-REBUILD.md Slice 5A). TEST-LINKED: Foundation, ImageIO and SQLite via `FilerStore`.
//
// `apply` takes a `FilerGrant`, so with no grant there is nothing to call. A note is made from a DRAFT the person already saw: the text, title and folder are the draft's own and no
// reply is read here. Each note gets a History row written `planned` before the sync server is asked, the note's id is kept the moment the sync server gives it, and a retry of the same draft carries on
// from what is already there instead of making a second note. Pictures over the sync server's limit are resized first; anything else over it is named in the note and in the result, never
// dropped. A note does not touch the file it came from. Undo archives the note: it is never deleted.

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a History row of a note remembers, in `run_file.tx`.
struct FilerNoteTx: Codable, Equatable, Sendable {
    var draftID: String
    var noteID: String?
    var title: String
    var folder: String
    var fileIDs: [Int64]
    /// The names of the files attached so far.
    var attached: [String] = []
    /// The the sync server account the note was made under, and the stamp it was made with. nil on a note made before the direct upload.
    var userID: String?
    var userName: String?
    var updated: Int64?
    /// Whether the sync server has been asked to make the note and said yes. nil (a note made before the direct upload) means it was.
    var created: Bool?
}

/// What was kept of a note made from a draft, so a retry does not make a second one. `syncnote:<draft id>` in the library's meta.
struct FilerNoteMade: Codable, Equatable, Sendable {
    var noteID: String
    var runFileID: Int64
    var attached: [Int64]
    /// The stamp and account the note was started with, and whether the sync server has made it yet. A retry of a note that is not created sends the same id and stamp.
    var updated: Int64?
    var userID: String?
    var userName: String?
    var created: Bool?

    var isCreated: Bool { created ?? true }
}

struct FilerNoteOutcome: Equatable, Sendable {
    enum Kind: String, Sendable { case made, madeIncomplete, waits, failed }
    var draftID: String
    var kind: Kind
    var noteID: String?
    var fileIDs: [Int64]
    /// Plain words for the row and the status line.
    var words: String
    var attached = 0
    /// File name to why it is not in the note.
    var notAttached: [String: String] = [:]
    /// Whether the note now exists in the sync server (and so the original must not be treated as "not noted").
    var exists: Bool { kind == .made || kind == .madeIncomplete }
}

struct FilerNoteUndoReport: Equatable, Sendable {
    var archived = 0
    /// Notes the person had already deleted in the sync server: nothing was written to them.
    var alreadyGone = 0
    var blocked: [String] = []
}

/// Makes a smaller copy of a picture. The default writes JPEGs into a temporary folder; a test gives its own.
enum FilerPictureShrinker {
    static func shrink(path: String, limit: Int64) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let folder = NSTemporaryDirectory() + "filer-notes-" + UUID().uuidString
        guard (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let target = folder + "/" + ((path as NSString).lastPathComponent as NSString).deletingPathExtension + ".jpg"
        var side = 4_096
        while side >= 256 {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
               let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: target) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                if CGImageDestinationFinalize(out), let size = (try? FileManager.default.attributesOfItem(atPath: target))?[.size] as? Int64, size <= limit { return target }
            }
            side /= 2
        }
        try? FileManager.default.removeItem(atPath: folder)
        return nil
    }

    /// Removes the copy that was made, and its folder only when the folder is the one `shrink` made for it. Never anything else.
    static func discard(_ path: String) {
        try? FileManager.default.removeItem(atPath: path)
        let folder = (path as NSString).deletingLastPathComponent
        if (folder as NSString).lastPathComponent.hasPrefix("filer-notes-"), (try? FileManager.default.contentsOfDirectory(atPath: folder))?.isEmpty == true {
            try? FileManager.default.removeItem(atPath: folder)
        }
    }
}

final class FilerNoteApplier: @unchecked Sendable {
    let store: FilerStore
    private let connector: any FilerSyncConnecting
    private let settings: FilerSyncSettings
    private let shrink: @Sendable (String, Int64) -> String?
    private let now: @Sendable () -> Date
    private let newID: @Sendable () -> String
    /// Test seam: called after the sync server made the note and before its pictures, to cut a note short at the worst moment.
    var afterCreate: (@Sendable (FilerNoteDraft) -> Void)?
    /// Test seam: called with the note's id once it is written down and before the sync server is asked.
    var beforeCreate: (@Sendable (String) -> Void)?

    init(store: FilerStore, connector: any FilerSyncConnecting, settings: FilerSyncSettings = FilerSyncSettings(),
         shrink: @escaping @Sendable (String, Int64) -> String? = FilerPictureShrinker.shrink, now: @escaping @Sendable () -> Date = { Date() },
         newID: @escaping @Sendable () -> String = { FilerSyncClient.noteIDPrefix + UUID().uuidString.lowercased() }) {
        self.store = store
        self.connector = connector
        self.settings = settings
        self.shrink = shrink
        self.now = now
        self.newID = newID
    }

    private func waitsOrFails(_ failure: FilerSyncFailure) -> FilerNoteOutcome.Kind {
        [.unreachable, .notSetUp, .authNeeded].contains(failure.kind) ? .waits : .failed
    }

    /// The words for a note that belongs to another the sync server account than the one signed in now.
    static func otherAccount(_ title: String, owner: String?, now: String) -> String {
        String(format: LuskoToolWords.text("The note \"%@\" belongs to the sync server account %@, and Filer is signed in as %@. Sign in to that account to carry on with it."), "\(title)", owner ?? LuskoToolWords.text("it was made under"), "\(now)")
    }

    private func madeKey(_ draftID: String) -> String { "syncnote:\(draftID)" }

    func made(draftID: String) -> FilerNoteMade? {
        store.meta(madeKey(draftID)).flatMap { try? JSONDecoder().decode(FilerNoteMade.self, from: Data($0.utf8)) }
    }

    private func remember(_ made: FilerNoteMade?, draftID: String) {
        store.setMeta(madeKey(draftID), made.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
    }

    /// The run these notes are filed under: the one the files moved in, or a new one when there is none (a note alone).
    private func runID(_ given: Int64?, grant: FilerGrant, title: String, source: String, kind: String?) -> Int64? {
        if let given { return given }
        return try? store.createRun(kind: kind ?? grant.runKind, title: title, source: source, now: now().timeIntervalSince1970)
    }

    private static func request(for name: String) -> FilerMoveRequest {
        FilerMoveRequest(fileID: 0, fromPath: "", fileKey: "", forHash: "", contentSHA: nil, placePath: LuskoToolWords.text("The sync server"), folder: "", name: name, op: .copy)
    }

    private func row(_ draft: FilerNoteDraft, runID: Int64, tx: FilerNoteTx, state: String) -> Int64 {
        var record = FilerRunFileTx(request: Self.request(for: draft.title))
        record.sync = tx
        return (try? store.addRunFile(runID: runID, fileID: 0, name: draft.title, description: String(draft.markdown.prefix(600)), fromPath: "", toPath: LuskoToolWords.text("The sync server") + (draft.folder.isEmpty ? "" : ": " + draft.folder),
                                      op: "note", tx: record, state: state, now: now().timeIntervalSince1970)) ?? 0
    }

    private func settle(_ id: Int64, draft: FilerNoteDraft, tx: FilerNoteTx, state: String, note: String = "") {
        guard id != 0 else { return }
        var record = FilerRunFileTx(request: Self.request(for: draft.title))
        record.sync = tx
        store.settleRunFile(id: id, state: state, tx: record, note: note, now: now().timeIntervalSince1970)
    }

    // MARK: apply

    /// Makes each draft that is ready, one at a time. A draft that is not ready, or whose the sync server did not answer, is reported and nothing is made for it.
    func apply(_ drafts: [FilerNoteDraft], grant: FilerGrant, title: String, source: String, kind: String? = nil, runID given: Int64? = nil, isCancelled: @Sendable () -> Bool = { false }) async -> [FilerNoteOutcome] {
        var outcomes: [FilerNoteOutcome] = []
        var run: Int64? = given
        for draft in drafts {
            if isCancelled() { outcomes.append(FilerNoteOutcome(draftID: draft.id, kind: .waits, noteID: nil, fileIDs: draft.fileIDs, words: LuskoToolWords.text("Stopped before this note was made."))); continue }
            guard draft.ready else {
                outcomes.append(FilerNoteOutcome(draftID: draft.id, kind: .waits, noteID: nil, fileIDs: draft.fileIDs, words: draft.problem ?? LuskoToolWords.text("This note is not ready.")))
                continue
            }
            if run == nil { run = runID(given, grant: grant, title: title, source: source, kind: kind) }
            guard let run else {
                outcomes.append(FilerNoteOutcome(draftID: draft.id, kind: .failed, noteID: nil, fileIDs: draft.fileIDs, words: LuskoToolWords.text("The note could not be written down in History, so it was not made.")))
                continue
            }
            outcomes.append(await make(draft, runID: run))
        }
        if given == nil, let run { store.finishRun(id: run, now: now().timeIntervalSince1970) }
        return outcomes
    }

    /// What goes into a note as an attachment: the plan's files, then the frames chosen from its videos. A frame is kept under the negative of its number, so it can never be a file's id.
    struct Part { var key: Int64; var name: String; var path: String; var plan: FilerNoteDraft.Plan }

    static func parts(of draft: FilerNoteDraft) -> [Part] {
        draft.members.map { Part(key: $0.fileID, name: $0.name, path: $0.path, plan: $0.plan) } + draft.frames.map { Part(key: -Int64($0.number), name: $0.name, path: $0.path, plan: $0.plan) }
    }

    private func make(_ draft: FilerNoteDraft, runID: Int64) async -> FilerNoteOutcome {
        var tx = FilerNoteTx(draftID: draft.id, noteID: nil, title: draft.title, folder: draft.folder, fileIDs: draft.fileIDs)
        var kept = made(draftID: draft.id)
        var rowID: Int64
        let account: FilerSyncAccount
        do { account = try await connector.account() } catch {
            let failure = (error as? FilerSyncFailure) ?? .unreachable()
            if kept == nil {
                let planned = row(draft, runID: runID, tx: tx, state: "planned")
                settle(planned, draft: draft, tx: tx, state: "failed", note: failure.words)
            }
            return FilerNoteOutcome(draftID: draft.id, kind: waitsOrFails(failure), noteID: kept?.noteID, fileIDs: draft.fileIDs, words: failure.words)
        }
        if let kept {
            // A retry: the note's id is already written down. Carry on from what the sync server has.
            if let owner = kept.userID, owner != account.id {
                return FilerNoteOutcome(draftID: draft.id, kind: .failed, noteID: kept.noteID, fileIDs: draft.fileIDs, words: Self.otherAccount(draft.title, owner: kept.userName, now: account.name))
            }
            rowID = kept.runFileID
            tx.noteID = kept.noteID
            tx.userID = kept.userID ?? account.id
            tx.userName = kept.userName ?? account.name
            tx.updated = kept.updated
            tx.created = kept.created
            tx.attached = Self.parts(of: draft).filter { kept.attached.contains($0.key) }.map(\.name)
        } else {
            let stamp = Int64(now().timeIntervalSince1970 * 1_000)
            let id = newID()
            tx.noteID = id; tx.userID = account.id; tx.userName = account.name; tx.updated = stamp; tx.created = false
            rowID = row(draft, runID: runID, tx: tx, state: "planned")
            // Written down BEFORE the sync server is asked: if the app stops right after, the retry sends this same note.
            kept = FilerNoteMade(noteID: id, runFileID: rowID, attached: [], updated: stamp, userID: account.id, userName: account.name, created: false)
            remember(kept, draftID: draft.id)
        }
        if let pending = kept, !pending.isCreated, let id = tx.noteID {
            beforeCreate?(id)
            do {
                try await connector.createNote(FilerSyncNewNote(id: id, updated: pending.updated ?? Int64(now().timeIntervalSince1970 * 1_000), title: draft.title, markdown: draft.markdown,
                                                                 folder: draft.folder.isEmpty ? nil : draft.folder))
                var done = pending
                done.created = true
                kept = done
                tx.created = true
                remember(done, draftID: draft.id)
                settle(rowID, draft: draft, tx: tx, state: "planned")
            } catch {
                let failure = (error as? FilerSyncFailure) ?? .unreachable()
                settle(rowID, draft: draft, tx: tx, state: "failed", note: failure.words)
                return FilerNoteOutcome(draftID: draft.id, kind: waitsOrFails(failure), noteID: nil, fileIDs: draft.fileIDs, words: failure.words)
            }
            afterCreate?(draft)
        }
        guard var keep = kept else { return FilerNoteOutcome(draftID: draft.id, kind: .failed, noteID: nil, fileIDs: draft.fileIDs, words: LuskoToolWords.text("The note's id was lost.")) }

        var notAttached: [String: String] = [:]
        let parts = Self.parts(of: draft)
        for member in parts where !keep.attached.contains(member.key) {
            if member.plan == .report { notAttached[member.name] = String(format: LuskoToolWords.text("too large for the sync server (over %@ MB) and not a picture"), "\(settings.attachmentLimitBytes / 1_048_576)"); continue }
            var send = member.path
            var temporary: String?
            if member.plan == .shrink {
                guard let smaller = shrink(member.path, settings.attachmentLimitBytes) else { notAttached[member.name] = LuskoToolWords.text("too large for the sync server and could not be resized"); continue }
                send = smaller; temporary = smaller
            }
            defer { if let temporary { FilerPictureShrinker.discard(temporary) } }
            guard FileManager.default.fileExists(atPath: send) else { notAttached[member.name] = LuskoToolWords.text("the file is not there any more"); continue }
            // The bytes are read HERE, on this Mac, and those bytes (the shrunk copy's, for a shrunk picture) are what the sync server is given. A path never leaves this function.
            guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: send), options: .mappedIfSafe) else { notAttached[member.name] = LuskoToolWords.text("the file could not be read"); continue }
            do {
                try await connector.addAttachment(noteID: keep.noteID, data: bytes, name: member.name, type: FilerSyncClient.mimeType(data: bytes, name: member.name))
                keep.attached.append(member.key)
                tx.attached.append(member.name)
                remember(keep, draftID: draft.id)
            } catch {
                let failure = (error as? FilerSyncFailure) ?? .unreachable()
                notAttached[member.name] = failure.words
                // The sync server stopped answering: the rest would only fail the same way.
                if failure.kind == .unreachable { for rest in parts where !keep.attached.contains(rest.key) && notAttached[rest.name] == nil { notAttached[rest.name] = LuskoToolWords.text("The sync server did not answer") }; break }
            }
        }
        let complete = notAttached.isEmpty
        let count = keep.attached.count
        let words = complete ? String(format: count == 1 ? LuskoToolWords.text("Made the note \"%@\" in the sync server with %@ attachment.") : LuskoToolWords.text("Made the note \"%@\" in the sync server with %@ attachments."), draft.title, "\(count)")
                             : String(format: LuskoToolWords.text("Made the note \"%@\" in the sync server, but %@ did not go in: "), "\(draft.title)", "\(FilerBenchLook.plural(notAttached.count, "file"))") + notAttached.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: "; ") + "."
        settle(rowID, draft: draft, tx: tx, state: "done", note: complete ? "" : words)
        return FilerNoteOutcome(draftID: draft.id, kind: complete ? .made : .madeIncomplete, noteID: keep.noteID, fileIDs: draft.fileIDs, words: words, attached: count, notAttached: notAttached)
    }

    // MARK: undo

    /// Archives every note of a run that is still made. A note the sync server could not be asked about stays as it is and is reported.
    func undo(runID: Int64) async -> FilerNoteUndoReport {
        var report = FilerNoteUndoReport()
        for file in store.runFiles(runID: runID).reversed() where file.op == "note" {
            guard let tx = file.decoded?.sync, let noteID = tx.noteID, file.state == "done" || file.state == "failed" else { continue }
            // A note that the sync server never confirmed has nothing to archive.
            if tx.created == false, file.state == "failed" { continue }
            do {
                let account = try await connector.account()
                if let owner = tx.userID, owner != account.id {
                    report.blocked.append(Self.otherAccount(tx.title, owner: tx.userName, now: account.name))
                    continue
                }
                try await connector.archiveNote(id: noteID)
                settleUndone(file, tx: tx)
                report.archived += 1
            } catch {
                let failure = (error as? FilerSyncFailure) ?? .unreachable()
                if failure.kind == .deleted {
                    // Already gone: nothing is written to it, and there is nothing left to undo.
                    store.settleRunFile(id: file.id, state: "undone", note: LuskoToolWords.text("Already deleted in the sync server."), now: now().timeIntervalSince1970)
                    remember(nil, draftID: tx.draftID)
                    report.alreadyGone += 1
                    continue
                }
                report.blocked.append(String(format: LuskoToolWords.text("The note \"%@\" is still in the sync server. %@"), "\(tx.title)", "\(failure.whenArchiving)"))
            }
        }
        return report
    }

    private func settleUndone(_ file: FilerRunFile, tx: FilerNoteTx) {
        store.settleRunFile(id: file.id, state: "undone", note: LuskoToolWords.text("Archived in the sync server."), now: now().timeIntervalSince1970)
        remember(nil, draftID: tx.draftID)
    }
}

extension FilerApplier {
    /// A note whose run was cut short: the disk cannot say, but the id kept at the moment the sync server gave it can.
    func settleInterruptedNote(_ file: FilerRunFile) {
        guard let tx = file.decoded?.sync else {
            store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed while this note was being made, and what happened could not be told. Check the sync server."), now: Date().timeIntervalSince1970)
            return
        }
        if tx.noteID != nil, tx.created == false {
            store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed before this note was confirmed in the sync server. Making it again sends the same note, so there is never a second one."), now: Date().timeIntervalSince1970)
        } else if tx.noteID != nil {
            store.settleRunFile(id: file.id, state: "done", note: LuskoToolWords.text("Lusko closed while this note's files were going in. The note is in the sync server and may be missing some; Undo archives it."), now: Date().timeIntervalSince1970)
        } else {
            store.settleRunFile(id: file.id, state: "failed", note: String(format: LuskoToolWords.text("Lusko closed while this note was being made. Check the sync server for \"%@\" before making it again."), "\(tx.title)"), now: Date().timeIntervalSince1970)
        }
    }
}
