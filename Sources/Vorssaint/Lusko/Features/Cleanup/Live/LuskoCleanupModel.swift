// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the app's state for the new groups. Kept apart from `JunkCleaner`, so the scheduled cleanup, which cleans
// whatever the Cleaner has ticked, can never reach a person's files. APP ONLY: the logic it drives is in the test-linked
// files beside this folder.

import Combine
import Foundation

final class LuskoCleanupModel: ObservableObject {
    static let shared = LuskoCleanupModel()

    enum Scan: Equatable { case none, running, finished }
    enum Pass: Equatable {
        case waiting
        case moving(done: Int, of: Int)
        case finished(LuskoCleanupPassResult)
    }

    @Published private(set) var scan = Scan.none
    @Published private(set) var list = LuskoCleanupList()
    @Published private(set) var duplicates = LuskoCleanupGroups()
    @Published private(set) var similar = LuskoCleanupGroups()
    /// Files compared and to compare, and whether that is over.
    @Published private(set) var comparingFiles: (done: Int, of: Int)?
    @Published private(set) var comparedFiles = false
    /// Photos read and to read, while they are being compared.
    @Published private(set) var comparingPhotos: (done: Int, of: Int)?
    /// There were more files than are kept for comparing.
    @Published private(set) var incomplete = false
    @Published private(set) var progress = LuskoCleanupWalkResult()
    /// The walk is over; comparing may still be going on.
    @Published private(set) var walked = false
    @Published private(set) var pass: Pass?
    /// What the Cleaner stage of the same pass did.
    @Published private(set) var cleanerDone: (freed: Int64, failed: Int)?
    @Published private(set) var cleanerNote = LuskoCleanupCleanerNote()
    /// The files Undo can still put back.
    @Published private(set) var undoable: [LuskoCleanupMoved] = []
    @Published private(set) var undoResult: LuskoCleanupUndoResult?
    @Published private(set) var undoing = false

    private var cancel = LuskoDUCancel()
    private var token = UUID()
    private var cleanerWatch: AnyCancellable?
    private var resetWatch: AnyCancellable?
    /// The record is read and written on one queue.
    private let files = DispatchQueue(label: "cloud.noet.lusko.cleanup", qos: .userInitiated)
    private let record = LuskoCleanupRecord.standard

    private init() {
        // Cancelling, closing or scanning again from any surface drops what the last scan found.
        resetWatch = JunkCleaner.shared.$phase.dropFirst().sink { [weak self] phase in
            if phase == .idle || phase == .scanning { self?.reset() }
            // A clean of the Cleaner's own items has just written the record.
            if case .done = phase { self?.reloadUndo() }
        }
        reloadUndo()
    }

    var busy: Bool {
        if undoing { return true }
        switch pass {
        case .waiting, .moving: return true
        default: return false
        }
    }

    func reloadUndo() {
        files.async { [record] in
            let entries = record.load()
            DispatchQueue.main.async { self.undoable = entries }
        }
    }

    func setInclude(_ include: Bool, path: String, excluding claimed: [String] = []) {
        list.setInclude(include, path: path)
        duplicates.setInclude(include, path: path, excluding: claimed)
        similar.setInclude(include, path: path, excluding: claimed)
    }

    func selectExtras(duplicates id: String?, excluding claimed: [String]) { duplicates.selectExtras(id, excluding: claimed) }
    func selectExtras(similar id: String, excluding claimed: [String]) { similar.selectExtras(id, excluding: claimed) }

    // MARK: Scan

    func start() {
        reset()
        guard UserDefaults.standard.bool(forKey: DefaultsKey.cleanerLooksInFiles) else { return }
        let token = self.token
        let cancel = self.cancel
        scan = .running
        // A thread of its own: it is left unable to download cloud files, which no shared thread should be.
        let thread = Thread {
            LuskoCleanupScan().run(cancel: cancel) { event in
                DispatchQueue.main.async {
                    guard self.token == token else { return }
                    self.receive(event)
                }
            }
            DispatchQueue.main.async {
                guard self.token == token else { return }
                self.comparingPhotos = nil
                self.scan = .finished
            }
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func receive(_ event: LuskoCleanupScanEvent) {
        switch event {
        case let .walking(rows, checked):
            list.add(rows)
            progress.checked = checked
        case let .walked(rows, result):
            list.add(rows)
            progress = result
            walked = true
        case let .comparingFiles(done, total):
            comparingFiles = (done, total)
        case let .duplicates(groups):
            duplicates.add(groups)
        case let .comparingPhotos(done, total):
            comparedFiles = true
            comparingPhotos = (done, total)
        case let .similar(groups):
            comparedFiles = true
            similar.add(groups)
        case .incomplete:
            incomplete = true
        }
    }

    /// Ends the walk and keeps what was already found.
    func stop() { cancel.cancel() }

    func reset() {
        guard !busy else { return }
        cancel.cancel()
        cancel = LuskoDUCancel()
        token = UUID()
        cleanerWatch = nil
        scan = .none
        list = LuskoCleanupList()
        duplicates = LuskoCleanupGroups()
        similar = LuskoCleanupGroups()
        comparingFiles = nil
        comparedFiles = false
        comparingPhotos = nil
        incomplete = false
        walked = false
        progress = LuskoCleanupWalkResult()
        pass = nil
        cleanerDone = nil
        cleanerNote = LuskoCleanupCleanerNote()
        undoResult = nil
        reloadUndo()
    }

    // MARK: Clean

    private func engine() -> LuskoCleanupTrash { LuskoCleanupTrash(gate: LuskoCleanupGate(), record: record) }

    /// Moves the ticked files to the Trash. With a `cleaner`, whose own clean the caller starts next, the files wait until
    /// it says it is done: what the Cleaner takes may be the file a group meant to keep.
    func clean(_ rows: [LuskoCleanupRow], groups: [LuskoCleanupGroup], emptiesTrash: Bool, after cleaner: JunkCleaner?) {
        guard !rows.isEmpty || !groups.isEmpty, !busy else { return }
        cancel.cancel()
        token = UUID()
        scan = .none
        pass = .waiting
        undoResult = nil
        cleanerDone = nil
        cleanerNote = LuskoCleanupCleanerNote()
        // Made here, on the person's click: the approval the mover's Trash call requires.
        let approval = FilerPersonCommands.approval(what: "Cleaner: move files to the Trash")
        guard let cleaner else {
            move(rows, groups: groups, emptiesTrash: emptiesTrash, approval: approval)
            return
        }
        cleanerWatch = cleaner.$phase.sink { [weak self] phase in
            guard let self, case let .done(freed, failed) = phase else { return }
            self.cleanerDone = (freed, failed)
            self.cleanerNote = cleaner.lastPass
            self.cleanerWatch = nil
            self.move(rows, groups: groups, emptiesTrash: emptiesTrash, approval: approval)
        }
    }

    private func move(_ rows: [LuskoCleanupRow], groups: [LuskoCleanupGroup], emptiesTrash: Bool, approval: PersonApproval) {
        let total = rows.count + groups.reduce(0) { $0 + $1.rows.filter(\.include).count }
        pass = .moving(done: 0, of: total)
        let trash = engine()
        files.async { [record, cleanerNote] in
            let result = trash.run(rows, groups: groups, emptiesTrash: emptiesTrash, approval: approval, after: cleanerNote) { done in
                DispatchQueue.main.async {
                    if case .moving = self.pass { self.pass = .moving(done: done, of: total) }
                }
            }
            let entries = record.load()
            DispatchQueue.main.async {
                self.undoable = entries
                self.pass = .finished(result)
                self.list = LuskoCleanupList()
                // A group this pass left with one file is gone, so nothing can take it next.
                self.duplicates.rebuild(gate: trash.gate)
                self.similar.rebuild(gate: trash.gate)
            }
        }
    }

    // MARK: Undo

    func undo() {
        guard !busy, JunkCleaner.shared.phase != .cleaning else { return }
        undoing = true
        files.async { [record] in
            let result = LuskoCleanupUndo(record: record).run()
            let entries = record.load()
            DispatchQueue.main.async {
                self.undoable = entries
                self.undoResult = result
                self.undoing = false
            }
        }
    }

    /// Rows found on the walking threads, waiting to be shown.
    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var rows: [LuskoCleanupRow] = []
        func add(_ row: LuskoCleanupRow) { lock.lock(); rows.append(row); lock.unlock() }
        func take() -> [LuskoCleanupRow] { lock.lock(); defer { lock.unlock() }; let out = rows; rows = []; return out }
    }
}
