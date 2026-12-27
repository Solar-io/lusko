// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The process that changes the installed app while Lusko is not running: this same binary, started with `flag`
// just before Lusko quits. It holds a lock (a Lusko opened meanwhile exits), works in steps that are undone in
// reverse when one fails, and leaves the outcome for the next launch. TEST-LINKED.
//
// Any local process can start this binary with the flag, and Lusko holds permissions. So the request is not
// trusted: the helper only ever replaces the app it runs from, checks what it installs again itself, takes a way
// back only from the backup folder, and deletes only an updater's download folder.

import Darwin
import Foundation

enum LuskoSwapHelper {
    static let flag = "--lusko-swap"

    enum Operation: String, Codable { case update, goBack }

    struct Request: Codable {
        var operation: Operation
        var pid: Int32
        /// Update: the verified app, and its unpacked download folder when it may be deleted.
        var newApp: String?
        var download: String?
    }

    struct Outcome: Codable, Equatable {
        var operation: Operation
        var ok: Bool
        var reason: String?
    }

    /// The points after which a test makes a step fail, or stops dead.
    enum Step: String, CaseIterable {
        case backup, stage, verify, swap
        case stageApp, buildData, data, meetings, webStore, preferences, app

        static let update: [Step] = [.backup, .stage, .verify, .swap]
        static let goBack: [Step] = [.stageApp, .buildData, .data, .meetings, .webStore, .preferences, .app]
    }

    /// Thrown by a test's checkpoint to stand for power loss: nothing is undone.
    struct Stop: Error {}

    struct Environment {
        var paths: LuskoRecoveryPaths
        var defaults: LuskoDefaultsStoring
        /// Signature and Team ID; throws when the app must not be installed.
        var verify: (URL) throws -> Void
        var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
        var checkpoint: (Step) throws -> Void = { _ in }
        var log: (String) -> Void = { NSLog("Lusko: %@", $0) }
        var mountTable: () -> [String] = { [] }
        /// What the running build leaves in place inside the saved stores.
        var leftInPlace: [String] = LuskoRecovery.excluded
    }

    // MARK: - Tools

    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func verifyApp(_ app: URL, run: LuskoUpdateSupport.ToolRunner = LuskoSwapHelper.run) throws {
        if let problem = LuskoUpdateSupport.signatureProblem(app: app, run: run) {
            throw LuskoRecovery.Failure(message: problem)
        }
    }

    /// The copy about to be exchanged in: a real folder (a link could be changed after the check), Lusko, a build
    /// on the right side of the one running, and signed.
    private static func check(staged: URL, build allowed: (Int) -> Bool, environment: Environment) throws {
        let type = try FileManager.default.attributesOfItem(atPath: staged.path)[.type] as? FileAttributeType
        let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        guard type == .typeDirectory, info?["CFBundleIdentifier"] as? String == LuskoUpdateSupport.expectedBundleID,
              let build = LuskoUpdateSupport.runningBuildNumber(infoDictionary: info), allowed(build) else {
            throw LuskoRecovery.Failure(message: "That is not a Lusko build that can be installed here.")
        }
        try environment.verify(staged)
    }

    /// Deletes a spent download, and nothing else: links are resolved before the updater's own rule is asked.
    static func removeDownload(_ path: String, downloads: URL) {
        let folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard LuskoUpdateSupport.isRemovableDownload(folder, downloads: downloads.resolvingSymlinksInPath()) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Exchanges two items in one step: there is never a moment when either name holds nothing.
    static func exchange(_ one: URL, _ other: URL) throws {
        guard renamex_np(one.path, other.path, UInt32(RENAME_SWAP)) == 0 else {
            throw LuskoRecovery.Failure(message: "Could not replace \(other.lastPathComponent): \(String(cString: strerror(errno))).")
        }
    }

    /// Where the next app waits, beside the installed one. No `.app`, so macOS does not see a second Lusko.
    static func stagedApp(beside installed: URL) -> URL {
        installed.deletingLastPathComponent().appendingPathComponent(".lusko-staged-app", isDirectory: true)
    }

    // MARK: - Lock

    /// The open, locked descriptor, or nil when another process holds it.
    static func lock(_ file: URL) -> Int32? {
        try? LuskoRecovery.makeFolder(file.deletingLastPathComponent())
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); return nil }
        return descriptor
    }

    /// Whether a helper is at work. Creates nothing.
    static func isRunning(_ paths: LuskoRecoveryPaths? = .live) -> Bool {
        guard let paths else { return false }
        let descriptor = open(paths.lockFile.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 { return errno == EWOULDBLOCK }
        flock(descriptor, LOCK_UN)
        return false
    }

    // MARK: - Transaction

    private struct Transaction {
        let environment: Environment
        private var undo: [() throws -> Void] = []

        init(_ environment: Environment) { self.environment = environment }

        /// `back` is registered before `action`, so it must cope with a step that stopped halfway.
        mutating func step(_ step: Step, undo back: @escaping () throws -> Void, _ action: () throws -> Void) throws {
            undo.append(back)
            try action()
            try environment.checkpoint(step)
        }

        func rollBack() {
            for back in undo.reversed() {
                do { try back() } catch { environment.log("Could not undo a step: \(error.localizedDescription)") }
            }
        }
    }

    private static func transaction(_ environment: Environment, _ body: (inout Transaction) throws -> Void) throws {
        var work = Transaction(environment)
        do {
            try body(&work)
        } catch let stop as Stop {
            throw stop
        } catch {
            work.rollBack()
            throw error
        }
    }

    // MARK: - Update

    /// Backup, copy beside, check, exchange. The data is only read.
    static func update(installed: URL, newApp: URL, version: String, build: Int, environment: Environment) throws {
        let paths = environment.paths
        let staged = stagedApp(beside: installed)
        var backup: LuskoRecovery.Backup?
        var swapped = false
        try transaction(environment) { work in
            try work.step(.backup, undo: {
                if let backup { try FileManager.default.removeItem(at: backup.url) }
            }) {
                backup = try LuskoRecovery.backUp(paths: paths, app: installed, version: version, build: build,
                                                  preferences: environment.defaults.persistentDomain(forName: paths.bundleID) ?? [:])
            }
            try work.step(.stage, undo: {
                if LuskoRecovery.exists(staged) { try FileManager.default.removeItem(at: staged) }
            }) {
                try? FileManager.default.removeItem(at: staged)
                try LuskoRecovery.copy(newApp, to: staged)
            }
            try work.step(.verify, undo: {}) { try check(staged: staged, build: { $0 > build }, environment: environment) }
            try work.step(.swap, undo: { if swapped { try exchange(staged, installed) } }) {
                try exchange(staged, installed)
                swapped = true
            }
        }
        // The displaced app is in the backup.
        try? FileManager.default.removeItem(at: staged)
        LuskoRecovery.prune(paths)
    }

    // MARK: - Go back

    /// Puts the saved app and its data back. Everything is built beside what is live and exchanged, the app last:
    /// if power is lost before that, the newer app opens the older data and upgrades it again, as after any update.
    static func goBack(installed: URL, backup: LuskoRecovery.Backup, runningBuild: Int, environment: Environment) throws {
        let paths = environment.paths
        guard !LuskoReset.hasMountedDrives(support: paths.support, mountTable: environment.mountTable()) else {
            throw LuskoRecovery.Failure(message: "Disconnect your cloud drives in Cloud Mount first.")
        }
        let stagedApp = stagedApp(beside: installed)
        let stagedData = LuskoRecovery.goBackFolder(paths)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = format.string(from: Date())
        /// To the Trash under a name a person can find; never deleted, it may be the only copy.
        func discard(_ url: URL, as name: String) {
            guard LuskoRecovery.exists(url) else { return }
            // Nothing takes a deleted clip out of the Trash, so no clipboard goes there.
            LuskoRecovery.removeClipboardStores(in: url)
            var target = url.deletingLastPathComponent().appendingPathComponent(name)
            do { try FileManager.default.moveItem(at: url, to: target) } catch { target = url }
            do { try environment.trash(target) } catch { environment.log("\(target.path) was not moved to the Trash.") }
        }
        // Left by a go back that lost power.
        discard(stagedData, as: "Lusko data left over \(stamp)")
        discard(stagedApp, as: "Lusko left over \(stamp).app")

        var dataSwapped = false, appSwapped = false
        var text: [(url: URL, old: Data?)] = []
        var movedStorage: [(from: URL, to: URL)] = []
        var previous: [String: Any]?
        try transaction(environment) { work in
            try work.step(.stageApp, undo: {
                if !appSwapped, LuskoRecovery.exists(stagedApp) { try FileManager.default.removeItem(at: stagedApp) }
            }) {
                try LuskoRecovery.copy(backup.app, to: stagedApp)
                try check(staged: stagedApp, build: { $0 < runningBuild }, environment: environment)
            }
            try work.step(.buildData, undo: {
                // Once exchanged back, this holds the copy that was built. Otherwise it is left alone.
                if !dataSwapped, LuskoRecovery.exists(stagedData) { try FileManager.default.removeItem(at: stagedData) }
            }) {
                try LuskoRecovery.makeFolder(paths.support)
                try LuskoRecovery.buildData(from: backup, live: paths.support, into: stagedData,
                                            leftInPlace: environment.leftInPlace)
            }
            try work.step(.data, undo: {
                if dataSwapped { try exchange(stagedData, paths.support); dataSwapped = false }
            }) {
                try exchange(stagedData, paths.support)
                dataSwapped = true
            }
            // From here `stagedData` holds the newer data.
            try work.step(.meetings, undo: {
                for item in text.reversed() {
                    if let old = item.old { try old.write(to: item.url, options: .atomic) }
                    else if LuskoRecovery.exists(item.url) { try FileManager.default.removeItem(at: item.url) }
                }
            }) {
                try LuskoRecovery.putBackText(from: backup, into: paths.companion, undo: &text)
            }
            try work.step(.webStore, undo: {
                for move in movedStorage.reversed() { try FileManager.default.moveItem(at: move.to, to: move.from) }
            }) {
                // Without the saved copy of the sheets, its storage is the only one.
                guard LuskoRecovery.exists(backup.data.appendingPathComponent(LuskoJotCalcBackup.mirrorPath)) else { return }
                for (index, storage) in LuskoRecovery.jotCalcStorage(paths).enumerated() {
                    let aside = stagedData.appendingPathComponent("jotcalc-web-storage-\(index)", isDirectory: true)
                    try FileManager.default.moveItem(at: storage, to: aside)
                    movedStorage.append((storage, aside))
                }
            }
            try work.step(.preferences, undo: {
                if let previous { environment.defaults.setPersistentDomain(previous, forName: paths.bundleID) }
            }) {
                let current = environment.defaults.persistentDomain(forName: paths.bundleID) ?? [:]
                var restored = LuskoRecovery.restoredPreferences(saved: try LuskoRecovery.preferences(of: backup),
                                                                 current: current)
                restored[LuskoUpdateSupport.leftBuildKey] = runningBuild
                previous = current
                environment.defaults.setPersistentDomain(restored, forName: paths.bundleID)
            }
            try work.step(.app, undo: {
                if appSwapped { try exchange(stagedApp, installed); appSwapped = false }
            }) {
                try exchange(stagedApp, installed)
                appSwapped = true
            }
        }
        discard(stagedData, as: "Lusko data replaced \(stamp)")
        discard(stagedApp, as: "Lusko replaced \(stamp).app")
    }

    // MARK: - Result

    static func record(_ outcome: Outcome, paths: LuskoRecoveryPaths) {
        try? LuskoRecovery.makeFolder(paths.backups)
        try? JSONEncoder().encode(outcome).write(to: paths.resultFile, options: .atomic)
    }

    /// The last operation's outcome, once.
    static func takeOutcome(_ paths: LuskoRecoveryPaths? = .live) -> Outcome? {
        guard let paths, let data = try? Data(contentsOf: paths.resultFile) else { return nil }
        try? FileManager.default.removeItem(at: paths.resultFile)
        return try? JSONDecoder().decode(Outcome.self, from: data)
    }

    // MARK: - The process

    /// What a request does to `bundle`, the app the helper runs from.
    static func perform(_ request: Request, bundle: URL, downloads: URL, environment: Environment) throws {
        let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        guard bundle.pathExtension == "app", let build = LuskoUpdateSupport.runningBuildNumber(infoDictionary: info) else {
            throw LuskoRecovery.Failure(message: "Lusko is not running from an app.")
        }
        switch request.operation {
        case .update:
            guard let newApp = request.newApp else { throw LuskoRecovery.Failure(message: "No new app was given.") }
            try update(installed: bundle, newApp: URL(fileURLWithPath: newApp, isDirectory: true),
                       version: info?["CFBundleShortVersionString"] as? String ?? "unknown", build: build,
                       environment: environment)
            if let download = request.download { removeDownload(download, downloads: downloads) }
        case .goBack:
            guard let backup = LuskoRecovery.savedApp(environment.paths, runningBuild: build) else {
                throw LuskoRecovery.Failure(message: "There is no saved copy to go back to.")
            }
            try goBack(installed: bundle, backup: backup, runningBuild: build, environment: environment)
        }
    }

    /// Started by Lusko just before it quits. The request goes through a pipe, not the arguments every process can read.
    static func start(_ request: Request, executable: URL? = Bundle.main.executableURL) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = [flag]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request))
        try input.fileHandleForWriting.close()
    }

    /// What the next launch says went wrong. A disk that filled after the check is named with the room needed.
    static func reason(for error: Error, operation: Operation, bundle: URL, paths: LuskoRecoveryPaths) -> String {
        guard operation == .update, LuskoUpdateSupport.isOutOfSpace(error) else { return error.localizedDescription }
        let needed = LuskoRecovery.spaceNeeded(paths: paths, app: bundle, appCopies: 2)
        return LuskoUpdateSupport.diskFullMessage(needed: needed, available: LuskoRecovery.availableSpace(at: paths.appSupport))
    }

    static func runAndExit() -> Never {
        setsid()
        signal(SIGHUP, SIG_IGN)
        let bundle = Bundle.main.bundleURL
        guard let request = try? JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile()),
              bundle.pathExtension == "app", let paths = LuskoRecoveryPaths.live,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              let descriptor = lock(paths.lockFile) else { exit(1) }
        var waited = 0
        while kill(request.pid, 0) == 0, waited < 200 { usleep(100_000); waited += 1 }
        guard kill(request.pid, 0) != 0 else {
            record(Outcome(operation: request.operation, ok: false, reason: "Lusko did not quit."), paths: paths)
            exit(1)
        }
        var environment = Environment(paths: paths, defaults: UserDefaults.standard,
                                      verify: { try verifyApp($0) })
        environment.mountTable = { LuskoProcessInspector.mountTable() }
        var outcome = Outcome(operation: request.operation, ok: true, reason: nil)
        do {
            try perform(request, bundle: bundle, downloads: downloads, environment: environment)
        } catch {
            outcome.ok = false
            outcome.reason = reason(for: error, operation: request.operation, bundle: bundle, paths: paths)
        }
        record(outcome, paths: paths)
        UserDefaults.standard.synchronize()
        // Released first, or the Lusko being opened would see it and exit.
        flock(descriptor, LOCK_UN)
        close(descriptor)
        _ = run("/usr/bin/open", ["-n", bundle.path])
        exit(outcome.ok ? 0 : 1)
    }
}
