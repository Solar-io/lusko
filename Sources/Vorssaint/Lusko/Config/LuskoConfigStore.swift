// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// ============================================================================
// WHAT THIS GUARANTEES, AND — MORE IMPORTANTLY — WHAT IT DOES NOT
// ============================================================================
//
// GUARANTEED
//
//   * A reader never sees a half-written file. Every write goes to a temporary
//     file, is `fsync`ed, and is then swapped in by `replaceItemAt`, which is
//     a rename. A rename is atomic on APFS and on HFS+.
//
//   * An unreadable file is never destroyed. If `config.json` cannot be parsed
//     it is MOVED ASIDE before anything is allowed to write, under a name that
//     is never a save target. If the move itself fails, ALL writing stops for
//     the rest of the process — losing this session's settings is cheaper than
//     losing the file the user typed.
//     (That behaviour is not new here. It is carried across verbatim from
//     `LuskoKit/Config/ConfigStore.swift` in the pre-fork repository, where it
//     was written in response to a real defect that destroyed a hand-edited
//     config AND its backup. It is not re-derived, and it must not be
//     "simplified".)
//
//   * `config.json.bak` is never rotated over by a failed load. Rotation copies
//     the CURRENT `config.json` to `.bak` — and after a quarantine there is no
//     `config.json` to copy, because it was moved. The backup that is most
//     likely to be the last good copy therefore survives. This is a consequence
//     of the ordering, so DO NOT reorder the two steps.
//
// NOT GUARANTEED — read this before relying on it
//
//   * ISOLATION BETWEEN WRITERS. An atomic rename means a reader sees either
//     the old file or the new one. It does NOT mean two writers cannot lose
//     each other's edits: both can read, both can edit their own copy, and the
//     second rename simply wins. There is no lock, no flock, no lease.
//
//     What this file does instead is a compare-and-swap. The store remembers
//     the (device, inode, size, modification time) of the file it last read or
//     wrote; before it renames, it re-reads them. If they moved, the write is
//     REFUSED and reported rather than performed.
//
//     That narrows the window to the microseconds between the `stat` and the
//     `rename`. It does not close it. If you need a closed window, you need a
//     lock file and every writer has to honour it — which would mean the
//     `vim` and the `jq > config.json` that this layer exists to support would
//     have to honour it too, and they will not. The compare-and-swap is chosen
//     because it is honest about the same constraint the editors are under.
//
//   * ORDERING BETWEEN PROCESSES. Last writer wins among writers that all pass
//     their compare-and-swap.
//
// ============================================================================

import Foundation
import os

/// Where Lusko's own configuration lives.
enum LuskoConfigPaths {
    /// Used when there is no bundle — i.e. in the test binary. It is the same
    /// identifier the release bundle carries, so a test that accidentally
    /// escapes its temporary directory lands somewhere recognisable rather
    /// than somewhere surprising.
    static let fallbackBundleIdentifier = "cloud.noet.lusko"

    static var containerURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let identifier = Bundle.main.bundleIdentifier ?? fallbackBundleIdentifier
        return base.appendingPathComponent(identifier, isDirectory: true)
    }

    static var configFile: URL {
        containerURL.appendingPathComponent("config.json")
    }

    static let logSubsystem = "cloud.noet.lusko"
}

/// The identity of a file as this store last saw it. The compare-and-swap
/// token described in the header.
struct LuskoFileStamp: Equatable, Sendable {
    var device: Int64
    var inode: UInt64
    var size: Int64
    var modified: timespec

    static func == (lhs: LuskoFileStamp, rhs: LuskoFileStamp) -> Bool {
        lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.size == rhs.size
            && lhs.modified.tv_sec == rhs.modified.tv_sec
            && lhs.modified.tv_nsec == rhs.modified.tv_nsec
    }

    /// nil when the file does not exist, which is itself a meaningful state
    /// and is compared like any other.
    static func of(_ url: URL) -> LuskoFileStamp? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return LuskoFileStamp(device: Int64(info.st_dev),
                              inode: UInt64(info.st_ino),
                              size: Int64(info.st_size),
                              modified: info.st_mtimespec)
    }
}

/// `config.json` on disk, plus the in-memory document.
final class LuskoConfigStore {
    static let shared = LuskoConfigStore()

    let fileURL: URL
    private(set) var document: LuskoConfigDocument

    /// Whether Dictation's clean-up is on. Read when the file loads, to carry the Dictation model into `ai` (`LuskoAIMigration`).
    let dictationCleanupOn: () -> Bool

    /// Everything wrong right now: parse failures, and every problem the
    /// document itself reports.
    private(set) var problems: [LuskoConfigProblem] = []

    /// The raw error from the last failed load, for logs and tests.
    private(set) var loadFailure: (any Error)?

    /// Where an unreadable original was moved to. `nil` when there was nothing
    /// to preserve OR when the move failed — and those two are told apart by
    /// `isWriteBlocked`, which is only ever true in the second case.
    private(set) var preservedAt: URL?

    /// Set only when an unreadable original could NOT be moved to safety.
    /// While it is true, nothing is written at all.
    private(set) var isWriteBlocked = false

    /// The compare-and-swap token. See the header.
    private(set) var expectedStamp: LuskoFileStamp?

    /// Called after a reload that actually changed the document — the hook the
    /// watcher and the settings UI hang off.
    var onExternalChange: (() -> Void)?

    /// Told why a write did not land. Autosave has no caller to hand the outcome to.
    var onSaveFailed: ((String) -> Void)?

    /// Told that the file could not be read, with the line when the parser gave one.
    var onLoadFailed: ((String) -> Void)?
    private var hasLoaded = false

    /// What to say about a file that could not be read.
    var loadFailureNotice: String? {
        guard let loadFailure else { return nil }
        let text = "\(loadFailure)"
        let line = text.range(of: #"line \d+"#, options: .regularExpression).map { " (\(text[$0]))" } ?? ""
        return "\(fileURL.lastPathComponent) has an error\(line). Your last good settings are being used."
    }

    private let log = Logger(subsystem: LuskoConfigPaths.logSubsystem, category: "config")
    private let isEphemeral: Bool
    private var isDirty = false
    private let autosaveDelay: TimeInterval
    private var autosave: DispatchWorkItem?

    // MARK: - Life cycle

    init(fileURL: URL = LuskoConfigPaths.configFile,
         autosaveDelay: TimeInterval = 2,
         dictationCleanupOn: @escaping () -> Bool = LuskoAICentralStore.dictationCleanupFromDefaults) {
        self.fileURL = fileURL
        self.document = LuskoConfigDocument()
        self.dictationCleanupOn = dictationCleanupOn
        self.isEphemeral = false
        self.autosaveDelay = autosaveDelay
        load()
    }

    /// In-memory only. Never touches a filesystem, never writes.
    init(inMemory document: LuskoConfigDocument) {
        self.fileURL = URL(fileURLWithPath: "/dev/null")
        self.document = document
        self.dictationCleanupOn = { false }
        self.isEphemeral = true
        self.autosaveDelay = 2
        self.problems = document.problems
    }

    /// What the AI gates read for the central section (`LuskoAICentralStore.effective`). nil = unreadable, every AI tool held.
    var effectiveCentralAI: LuskoAICentralConfig? {
        LuskoAICentralStore.effective(document, dictationCleanupOn: dictationCleanupOn())
    }

    deinit { autosave?.cancel() }

    // MARK: - Load

    /// Re-reads the file. Safe to call at any time; this is what the watcher
    /// and the Reload button call.
    func reload() {
        let before = document
        load()
        if document != before { onExternalChange?() }
    }

    private func load() {
        defer { hasLoaded = true }
        loadFailure = nil
        preservedAt = nil
        var found: [LuskoConfigProblem] = []

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            log.info("no config at \(self.fileURL.path, privacy: .public); starting fresh")
            document = LuskoConfigDocument()
            expectedStamp = nil
            finishLoad(with: found)
            return
        }

        let stamp = LuskoFileStamp.of(fileURL)
        do {
            let data = try Data(contentsOf: fileURL)
            var loaded = try LuskoConfigDocument(serialized: data)
            let assigned = loaded.assignMissingDataStoreIdentifiers()
            // The one-time move of the per-tool AI setup into `ai`. Its backup is written by `writeAtomically`, before the file changes.
            let centralized = LuskoAIMigration.centralize(loaded, dictationCleanupOn: dictationCleanupOn())
            let migrated = loaded.aiEntry == nil && centralized.aiEntry != nil
            loaded = centralized
            document = loaded
            expectedStamp = stamp
            found = loaded.problems
            if assigned || migrated {
                // A generated identifier is worthless until it is on disk: see
                // `assignMissingDataStoreIdentifiers`.
                isDirty = true
                _ = writeNow(allowingExternalChanges: false)
            }
        } catch {
            loadFailure = error
            log.error("config load failed: \(String(describing: error), privacy: .public)")

            // A file broken while Lusko runs changes nothing: what was loaded stays in use, and the file stays
            // where it is for the person to fix. The old stamp makes every save a conflict, so it is not written over.
            if hasLoaded {
                found = document.problems
                found.append(LuskoConfigProblem(
                    scope: fileURL.lastPathComponent, severity: .error,
                    detail: "\(error). Lusko is still using your last good settings and has not written over "
                        + "your file. Fix it and Lusko reads it again."))
                finishLoad(with: found)
                if let notice = loadFailureNotice { onLoadFailed?(notice) }
                return
            }

            // ORDER IS LOAD-BEARING. The file we could not read is moved out of
            // the way BEFORE anything may write, under a name that is never a
            // save target. A later save therefore cannot overwrite it — and
            // cannot rotate over `.bak` either, because there is no longer a
            // `config.json` to rotate.
            //
            // Moving beats simply refusing to write: refusing leaves the app
            // unable to persist anything the user does next, which is a second,
            // quieter data loss.
            preservedAt = preserveUnreadableFile()

            // The copy from before the last save keeps sites and tools working while the file is fixed.
            let backup = preservedAt.flatMap { _ in try? Data(contentsOf: fileURL.appendingPathExtension("bak")) }
            document = backup.flatMap { try? LuskoConfigDocument(serialized: $0) } ?? LuskoConfigDocument()
            expectedStamp = LuskoFileStamp.of(fileURL)
            if document != LuskoConfigDocument() {
                isDirty = true
                _ = writeNow(allowingExternalChanges: false)
            }

            if let preservedAt {
                found.append(LuskoConfigProblem(
                    scope: fileURL.lastPathComponent, severity: .error,
                    detail: "\(error). Lusko started with the last good copy, or default settings, and did NOT "
                        + "overwrite your file — the original is beside it, named "
                        + "\(preservedAt.lastPathComponent). Fix it and rename it back "
                        + "to \(fileURL.lastPathComponent), or delete it."))
            } else {
                found.append(LuskoConfigProblem(
                    scope: fileURL.lastPathComponent, severity: .error,
                    detail: "\(error). Lusko could not read this file AND could not "
                        + "move it aside, so it is refusing to write ANYTHING for the "
                        + "rest of this run rather than risk destroying it. Nothing has "
                        + "been changed. Fix the file and restart Lusko."))
            }
        }
        finishLoad(with: found)
    }

    private func finishLoad(with found: [LuskoConfigProblem]) {
        problems = found
        publishProblems()
    }

    /// Renames the unreadable `config.json` to
    /// `config.json.unreadable-<timestamp>` and returns where it went.
    ///
    /// `.bak` is deliberately left alone: it may be the last good copy, and it
    /// is the user's most likely route back.
    private func preserveUnreadableFile() -> URL? {
        let stamp = LuskoConfigStore.timestampFormatter.string(from: Date())
        let directory = fileURL.deletingLastPathComponent()
        let base = "\(fileURL.lastPathComponent).unreadable-\(stamp)"

        var destination = directory.appendingPathComponent(base)
        var suffix = 1
        // Two failed launches within the same second must not clobber each other.
        while FileManager.default.fileExists(atPath: destination.path) {
            suffix += 1
            destination = directory.appendingPathComponent("\(base)-\(suffix)")
        }

        do {
            try FileManager.default.moveItem(at: fileURL, to: destination)
            log.error("""
                config.json could not be parsed; the original is preserved at \
                \(destination.path, privacy: .public) and was NOT overwritten
                """)
            return destination
        } catch {
            log.fault("""
                config.json is unreadable AND could not be moved aside \
                (\(String(describing: error), privacy: .public)); refusing to write \
                anything so the original survives
                """)
            isWriteBlocked = true
            return nil
        }
    }

    static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    // MARK: - Mutation

    /// The only way to change the document. Re-validates and schedules a
    /// flush; a mutation that changes nothing costs nothing.
    func mutate(_ body: (inout LuskoConfigDocument) -> Void) {
        var working = document
        body(&working)
        guard working != document else { return }
        document = working
        problems = mergeParseProblems(with: working.problems)
        publishProblems()
        isDirty = true
        scheduleAutosave()
    }

    /// Parse-level problems survive a mutation; document-level ones are
    /// recomputed. A quarantine notice must not disappear because the user
    /// then edited something in Settings.
    private func mergeParseProblems(with fresh: [LuskoConfigProblem]) -> [LuskoConfigProblem] {
        let parse = problems.filter { $0.scope == fileURL.lastPathComponent }
        return parse + fresh
    }

    // MARK: - Save

    enum SaveOutcome: Equatable {
        /// Written and `fsync`ed.
        case written
        /// Nothing to write.
        case unchanged
        /// `isWriteBlocked`: an unreadable original could not be preserved.
        case blocked
        /// The file changed underneath us. NOTHING was written.
        case conflict
        /// The write itself failed. NOTHING was changed on disk.
        case failed(String)
    }

    /// Flushes now, honouring the compare-and-swap.
    @discardableResult
    func save() -> SaveOutcome {
        writeNow(allowingExternalChanges: false)
    }

    /// Forces a write even if nothing changed, so the file exists and is
    /// inspectable straight away. Still honours `isWriteBlocked` and still
    /// honours the compare-and-swap: "write it now" is a request, not an
    /// override of the two rules that protect someone else's bytes.
    @discardableResult
    func saveNow() -> SaveOutcome {
        isDirty = true
        return writeNow(allowingExternalChanges: false)
    }

    /// The explicit escape hatch: write even though the file changed
    /// underneath us. Only ever called from a surface that has just TOLD the
    /// user their file moved and asked them what to do about it.
    @discardableResult
    func saveOverwritingExternalChanges() -> SaveOutcome {
        isDirty = true
        return writeNow(allowingExternalChanges: true)
    }

    @discardableResult
    private func writeNow(allowingExternalChanges: Bool) -> SaveOutcome {
        autosave?.cancel()
        autosave = nil

        guard isDirty else { return .unchanged }
        guard !isEphemeral else { isDirty = false; return .unchanged }
        guard !isWriteBlocked else {
            log.error("refusing to save: the unreadable original could not be preserved")
            return .blocked
        }

        if !allowingExternalChanges {
            let current = LuskoFileStamp.of(fileURL)
            if current != expectedStamp {
                log.error("refusing to save: config.json changed outside Lusko")
                noteConflict()
                return .conflict
            }
        }

        do {
            try writeAtomically(document.serialized())
            expectedStamp = LuskoFileStamp.of(fileURL)
            isDirty = false
            problems.removeAll { $0.scope == LuskoConfigStore.conflictScope || $0.scope == LuskoConfigStore.saveScope }
            publishProblems()
            return .written
        } catch {
            log.error("config save failed: \(String(describing: error), privacy: .public)")
            LuskoAppLog.shared.add("settings", "Saving \(fileURL.lastPathComponent) failed: \(error.localizedDescription)")
            problems.removeAll { $0.scope == LuskoConfigStore.saveScope }
            problems.append(LuskoConfigProblem(
                scope: LuskoConfigStore.saveScope, severity: .error,
                detail: "Your last change is not saved: \(error.localizedDescription)"))
            publishProblems()
            onSaveFailed?(error.localizedDescription)
            return .failed(String(describing: error))
        }
    }

    static let saveScope = "config.json (save)"
    static let conflictScope = "config.json (concurrent write)"

    private func noteConflict() {
        let problem = LuskoConfigProblem(
            scope: LuskoConfigStore.conflictScope, severity: .warning,
            detail: "\(fileURL.lastPathComponent) changed on disk after Lusko read it, "
                + "so Lusko did NOT write over it. Your edit to the file is intact; "
                + "Lusko's pending change is still in memory. Reload to take the file's "
                + "version, or save again from Settings to take Lusko's.")
        guard !problems.contains(problem) else { return }
        problems.append(problem)
        publishProblems()
    }

    /// Flushes any pending autosave immediately. For quit, and for tests.
    @discardableResult
    func flush() -> SaveOutcome { writeNow(allowingExternalChanges: false) }

    private func scheduleAutosave() {
        guard !isEphemeral, !isWriteBlocked else { return }
        autosave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        autosave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + autosaveDelay, execute: work)
    }

    /// `config.json.pre-central-ai`: the bytes from before the `ai` key first existed. Written once, never over an existing copy, and only when this
    /// save adds `ai` to a file that has none. If it cannot be written the save fails, so the file is never migrated without its backup.
    static let preCentralAIName = "config.json.pre-central-ai"

    private func preserveBeforeCentralAI() throws {
        guard document.aiEntry != nil, let original = try? Data(contentsOf: fileURL),
              !LuskoConfigStore.hasCentralAISection(original) else { return }
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent(LuskoConfigStore.preCentralAIName)
        guard !FileManager.default.fileExists(atPath: backup.path) else { return }
        guard FileManager.default.createFile(atPath: backup.path, contents: original, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    static func hasCentralAISection(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(LuskoJSONValue.self, from: data))?.objectValue?[LuskoConfigDocument.centralAIKey] != nil
    }

    private func writeAtomically(_ data: Data) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try preserveBeforeCentralAI()

        // Rotate the last known-good file first.
        //
        // NOTE the precondition this silently relies on: after a failed load
        // there IS no `config.json`, because `preserveUnreadableFile()` moved
        // it. So a bad file can never be rotated into `.bak` over a good one.
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let backup = fileURL.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: backup.path)
        }

        let temporary = directory.appendingPathComponent("config.\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: temporary.path, contents: nil,
                                       attributes: [.posixPermissions: 0o600])

        let handle = try FileHandle(forWritingTo: temporary)
        do {
            try handle.write(contentsOf: data)
            // fsync before rename: a rename that lands before the data does is
            // a zero-length config after a power loss.
            guard fsync(handle.fileDescriptor) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }

        _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temporary)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: fileURL.path)
    }

    // MARK: - The failure channel

    var report: LuskoConfigProblemReport {
        LuskoConfigProblemReport(
            generatedAt: LuskoConfigProblemReport.timestamp(),
            configPath: fileURL.path,
            writeBlocked: isWriteBlocked,
            preservedAt: preservedAt?.path,
            problems: problems)
    }

    private func publishProblems() {
        guard !isEphemeral else { return }
        report.writeOrRemove(besideConfigAt: fileURL)
    }
}
