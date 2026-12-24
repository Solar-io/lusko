// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield's decisions and its restore journal. Foundation-only, with the Mac behind `LuskoShareShieldSystem`, so
// the tests drive the shipped code. `Live/LuskoShareShieldService.swift` is the real system.
//
// The rule: what is about to be changed is written to disk BEFORE it is changed, and only that is ever put back. Quit
// restores; after a crash the next launch restores. The desktop cover is a window of this process, so it needs no
// journal: it cannot outlive Lusko.

import Foundation

/// One running app, told apart from a later launch of the same app (or another process with a reused pid).
struct LuskoShareShieldApp: Codable, Equatable {
    var pid: Int32
    var bundleID: String
    var launched: Date?

    func isSameProcess(as other: LuskoShareShieldApp) -> Bool {
        guard pid == other.pid, bundleID == other.bundleID else { return false }
        guard let mine = launched, let theirs = other.launched else { return launched == nil && other.launched == nil }
        return abs(mine.timeIntervalSince(theirs)) < 1
    }
}

struct LuskoShareShieldRunningApp: Equatable {
    var app: LuskoShareShieldApp
    var isHidden: Bool
}

/// What still has to be put back.
struct LuskoShareShieldJournal: Codable, Equatable {
    /// The Lusko process that made these changes.
    var ownerPID: Int32
    /// Apps the shield hid. Apps already hidden are never listed.
    var hidden: [LuskoShareShieldApp] = []
    /// The shortcut to run when the shield goes off.
    var offShortcut: String?
    /// How many launches have tried to put this back.
    var attempts = 0

    var isEmpty: Bool { hidden.isEmpty && offShortcut == nil }
}

struct LuskoShareShieldJournalStore {
    let file: URL

    /// A missing or unreadable file is no journal.
    func load() -> LuskoShareShieldJournal? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(LuskoShareShieldJournal.self, from: data)
    }

    /// Writes the journal, or removes the file when nothing is left to put back. False when the disk refused.
    @discardableResult
    func save(_ journal: LuskoShareShieldJournal) -> Bool {
        do {
            if journal.isEmpty {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            } else {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(journal).write(to: file, options: .atomic)
            }
            return true
        } catch {
            return false
        }
    }
}

/// What the shield needs of the Mac. Called on the main thread; completions arrive there too.
protocol LuskoShareShieldSystem: AnyObject {
    func runningApps() -> [LuskoShareShieldRunningApp]
    func hide(_ app: LuskoShareShieldApp)
    func unhide(_ app: LuskoShareShieldApp)
    func coverDesktop()
    func uncoverDesktop()
    func runShortcut(_ id: String, completion: @escaping (Bool) -> Void)
    /// For quitting: returns once the shortcut ended (true when it succeeded) or a time limit passed (false).
    func runShortcutAndWait(_ id: String) -> Bool
}

final class LuskoShareShieldEngine {
    enum Problem: Equatable {
        /// The journal could not be written, so nothing was changed.
        case notSaved
        case onShortcutFailed
        case offShortcutFailed
    }

    /// Launches that try an off shortcut that keeps failing before it is given up.
    static let maxAttempts = 3

    private let store: LuskoShareShieldJournalStore
    private let system: LuskoShareShieldSystem
    private let ownPID: Int32
    /// The copy on disk, kept here too so a removed or damaged file cannot strand anything.
    private var journal: LuskoShareShieldJournal?
    /// Counts turns, so a shortcut that ends late cannot touch a newer turn's journal.
    private var generation = 0

    private(set) var isOn = false { didSet { if isOn != oldValue { onChange?() } } }
    private(set) var problem: Problem? { didSet { if problem != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    init(store: LuskoShareShieldJournalStore, system: LuskoShareShieldSystem, ownPID: Int32) {
        self.store = store
        self.system = system
        self.ownPID = ownPID
    }

    func turnOn(_ settings: LuskoShareShieldSettings) {
        guard !isOn else { return }
        var next = journal ?? store.load() ?? LuskoShareShieldJournal(ownerPID: ownPID)
        let wanted = Set(settings.apps)
        let targets = system.runningApps()
            .filter { wanted.contains($0.app.bundleID) && !$0.isHidden && $0.app.pid != ownPID }
            .map(\.app)
        next.ownerPID = ownPID
        next.attempts = 0
        next.hidden += targets.filter { target in !next.hidden.contains { $0.isSameProcess(as: target) } }
        next.offShortcut = settings.offShortcut ?? next.offShortcut
        guard store.save(next) else {
            problem = .notSaved
            return
        }
        journal = next.isEmpty ? nil : next
        generation += 1
        let turn = generation
        problem = nil
        isOn = true
        if settings.coversDesktop { system.coverDesktop() }
        targets.forEach(system.hide)
        if let id = settings.onShortcut {
            system.runShortcut(id) { [weak self] succeeded in
                guard let self, self.generation == turn, !succeeded else { return }
                self.problem = .onShortcutFailed
            }
        }
    }

    func turnOff() {
        guard isOn else { return }
        isOn = false
        system.uncoverDesktop()
        restore()
    }

    /// Puts back what an earlier run left, unless that run is still going (`isRunning`).
    func recover(isRunning: (Int32) -> Bool) {
        guard !isOn, journal == nil, var left = store.load() else { return }
        guard left.ownerPID == ownPID || !isRunning(left.ownerPID) else { return }
        left.ownerPID = ownPID
        left.attempts += 1
        store.save(left)
        journal = left
        restore()
    }

    /// The same restore, finished before it returns: the process is about to end.
    func restoreForTermination() {
        if isOn {
            isOn = false
            system.uncoverDesktop()
        }
        generation += 1
        unhideJournaled()
        if let id = journal?.offShortcut, system.runShortcutAndWait(id) {
            journal?.offShortcut = nil
            saveJournal()
        }
    }

    private func restore() {
        generation += 1
        let turn = generation
        problem = nil
        unhideJournaled()
        guard let id = journal?.offShortcut else { return }
        system.runShortcut(id) { [weak self] succeeded in
            guard let self, self.generation == turn else { return }
            if !succeeded { self.problem = .offShortcutFailed }
            if succeeded || (self.journal?.attempts ?? 0) >= Self.maxAttempts {
                self.journal?.offShortcut = nil
                self.saveJournal()
            }
        }
    }

    private func unhideJournaled() {
        guard let hidden = journal?.hidden, !hidden.isEmpty else { return }
        let running = system.runningApps()
        for app in hidden where running.contains(where: { $0.app.isSameProcess(as: app) }) {
            system.unhide(app)
        }
        journal?.hidden = []
        saveJournal()
    }

    private func saveJournal() {
        guard let current = journal else { return }
        store.save(current)
        if current.isEmpty { journal = nil }
    }
}

/// Runs the chosen shortcuts one after another, so a quick off cannot overtake its on and leave a Focus on.
final class LuskoShareShieldShortcutRunner {
    private let queue = DispatchQueue(label: "lusko.shareShield.shortcuts", qos: .userInitiated)
    private let executable: String
    private let timeLimit: TimeInterval

    init(executable: String = LuskoAppleShortcuts.executable, timeLimit: TimeInterval = 60) {
        self.executable = executable
        self.timeLimit = timeLimit
    }

    private func runNow(_ id: String) -> Bool {
        let result = BoundedProcessRunner.run(executable, ["run", id], timeout: timeLimit, maxOutputBytes: 4096)
        return !result.timedOut && result.status == 0
    }

    func run(_ id: String, completion: @escaping (Bool) -> Void) {
        queue.async {
            let succeeded = self.runNow(id)
            DispatchQueue.main.async { completion(succeeded) }
        }
    }

    func runAndWait(_ id: String, limit: TimeInterval) -> Bool {
        final class Answer: @unchecked Sendable { var succeeded = false }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            answer.succeeded = self.runNow(id)
            done.signal()
        }
        return done.wait(timeout: .now() + limit) == .success && answer.succeeded
    }
}
