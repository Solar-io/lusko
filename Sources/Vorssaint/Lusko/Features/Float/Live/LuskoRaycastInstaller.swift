// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Installing Float's Raycast extension from Settings. APP-ONLY half: the thin
// Process runner around the pure plan in LuskoRaycastInstall.swift.
//
// Nothing runs until `install()` is called from the button. Lusko itself makes
// no network call: `npm ci` fetches the locked packages from the npm registry on its
// own. Foundation only (plus Combine for the status), so a headless harness can
// compile `LuskoRaycastRunner` together with the pure file.

import Combine
import Foundation

// MARK: - Runner (blocking; never call on the main thread)

final class LuskoRaycastRunner {
    static let raycastAppPath = "/Applications/Raycast.app"
    static let marker = ".mixer-installed"
    /// Content hash of the bundled source this copy was made from.
    static let hashFile = ".mixer-source-hash"

    let home: String
    let fm = FileManager.default
    /// Overridable so a harness can use a scratch directory.
    let installDir: String

    init(home: String = NSHomeDirectory(), installDir: String? = nil) {
        self.home = home
        self.installDir = installDir ?? LuskoRaycastPlanner.installDirectory(home: home)
    }

    struct Tools { let node: String; let npm: String; let npx: String; let dirs: [String] }

    var raycastFound: Bool { fm.fileExists(atPath: Self.raycastAppPath) }

    var installedPath: String? {
        fm.fileExists(atPath: installDir + "/" + Self.marker) ? installDir : nil
    }

    var searchDirs: [String] {
        let nvmRoot = home + "/.nvm/versions/node"
        let versions = (try? fm.contentsOfDirectory(atPath: nvmRoot)) ?? []
        return LuskoRaycastTools.searchDirs(home: home, nvmVersions: versions)
    }

    /// node, npm and npx must all be found, in directories of the same search.
    func discoverTools() -> Tools? {
        let dirs = searchDirs
        let exec: (String) -> Bool = { self.fm.isExecutableFile(atPath: $0) }
        guard let node = LuskoRaycastTools.find("node", in: dirs, isExecutable: exec) else { return nil }
        // Prefer npm/npx next to the node we picked, then the general order.
        let nodeDir = (node as NSString).deletingLastPathComponent
        let ordered = [nodeDir] + dirs
        guard let npm = LuskoRaycastTools.find("npm", in: ordered, isExecutable: exec),
              let npx = LuskoRaycastTools.find("npx", in: ordered, isExecutable: exec) else { return nil }
        return Tools(node: node, npm: npm, npx: npx, dirs: dirs)
    }

    /// Hash of the files `copySource` would copy from `source`; nil if unreadable.
    func fingerprint(of source: String) -> String? {
        guard let files = try? hashTree(source, prefix: "") else { return nil }
        return LuskoRaycastFingerprint.combine(files)
    }

    private func hashTree(_ dir: String, prefix: String) throws -> [(path: String, contentHash: String)] {
        var out: [(path: String, contentHash: String)] = []
        for name in try fm.contentsOfDirectory(atPath: dir) where LuskoRaycastPlanner.isCopied(name) {
            let full = dir + "/" + name
            var isDir: ObjCBool = false
            fm.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue {
                out += try hashTree(full, prefix: prefix + name + "/")
            } else {
                let data = try Data(contentsOf: URL(fileURLWithPath: full))
                out.append((prefix + name, LuskoRaycastFingerprint.sha256Hex(data)))
            }
        }
        return out
    }

    var storedHash: String? {
        (try? String(contentsOfFile: installDir + "/" + Self.hashFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func freshness(source: String?) -> LuskoRaycastFreshness {
        LuskoRaycastFreshness.evaluate(installed: installedPath != nil, installedHash: storedHash,
                                       bundledHash: source.flatMap { fingerprint(of: $0) })
    }

    func currentStatus(source: String? = nil) -> LuskoRaycastStatus {
        LuskoRaycastPlanner.initialStatus(raycastFound: raycastFound,
                                          nodeFound: discoverTools() != nil,
                                          installedAt: installedPath,
                                          outdated: freshness(source: source) == .stale)
    }

    /// Status plus what to do about it. An install that does not exist is
    /// never acted on.
    func syncPlan(source: String?, alreadyTried: Bool) -> (LuskoRaycastStatus, LuskoRaycastSyncAction) {
        let f = freshness(source: source)
        let status = currentStatus(source: source)
        let tools = raycastFound && discoverTools() != nil
        return (status, LuskoRaycastSync.decide(f, toolsAvailable: tools, alreadyTried: alreadyTried))
    }

    enum Outcome: Equatable { case installed(String); case failed(String) }

    /// Runs the whole plan. `source` is the bundled extension folder.
    func install(source: String, onStatus: @escaping (String) -> Void) -> Outcome {
        guard fm.fileExists(atPath: source + "/package.json") else {
            return .failed("The extension source is missing from this build of Lusko.")
        }
        guard fm.fileExists(atPath: source + "/package-lock.json") else {
            return .failed("The extension's package-lock.json is missing from this build of Lusko.")
        }
        guard raycastFound else { return .failed("Raycast was not found in /Applications.") }
        guard let tools = discoverTools() else {
            return .failed("Node.js (node, npm and npx) was not found. Looked in: "
                           + searchDirs.joined(separator: ", "))
        }
        let env = ["PATH": LuskoRaycastTools.childPath(nodePath: tools.node, dirs: tools.dirs),
                   "HOME": home, "NO_COLOR": "1", "CI": "1"]
        let sourceHash = fingerprint(of: source)
        let steps = LuskoRaycastPlanner.steps(npm: tools.npm, npx: tools.npx, installDir: installDir)
        try? fm.removeItem(atPath: installDir + "/" + Self.marker)

        for step in steps {
            onStatus(step.label)
            switch step.kind {
            case .copySource:
                if let error = copySource(from: source) { return .failed(error) }
            case .npmInstall:
                let r = run(step, environment: env, stopWhenReady: false)
                if r.timedOut || r.exitCode != 0 {
                    return .failed(LuskoRaycastOutput.failureMessage(
                        stderr: r.stderr, stdout: r.stdout, exitCode: r.exitCode,
                        timedOut: r.timedOut, step: "npm ci"))
                }
            case .rayDevelop:
                let r = run(step, environment: env, stopWhenReady: true)
                if !r.sawReady {
                    var message = LuskoRaycastOutput.failureMessage(
                        stderr: r.stderr, stdout: r.stdout, exitCode: r.exitCode,
                        timedOut: false, step: "ray develop")
                    if r.timedOut {
                        message = "Raycast did not report the extension ready within "
                            + "\(Int(step.timeout)) seconds.\n" + message
                    }
                    return .failed(message)
                }
            }
        }
        if let hash = sourceHash {
            try? hash.write(toFile: installDir + "/" + Self.hashFile, atomically: true, encoding: .utf8)
        }
        let stamp = ISO8601DateFormatter().string(from: Date()) + "\n"
        do { try stamp.write(toFile: installDir + "/" + Self.marker, atomically: true, encoding: .utf8) } catch {
            return .failed("Could not write the install marker: \(error.localizedDescription)")
        }
        return .installed(installDir)
    }

    /// Deletes the copied extension. Raycast may keep listing it until it is
    /// removed in Raycast's own Extensions settings.
    func remove() -> String? {
        do { if fm.fileExists(atPath: installDir) { try fm.removeItem(atPath: installDir) }; return nil } catch {
            return error.localizedDescription
        }
    }

    // MARK: Steps

    /// Fresh copy of the bundled source. node_modules from an earlier install
    /// is kept so a reinstall does not re-download everything.
    private func copySource(from source: String) -> String? {
        do {
            try fm.createDirectory(atPath: installDir, withIntermediateDirectories: true)
            let existing = (try? fm.contentsOfDirectory(atPath: installDir)) ?? []
            for name in existing where name != "node_modules" {
                try fm.removeItem(atPath: installDir + "/" + name)
            }
            try copyTree(source, to: installDir)
            return nil
        } catch {
            return "Could not copy the extension to \(installDir): \(error.localizedDescription)"
        }
    }

    private func copyTree(_ from: String, to: String) throws {
        for name in try fm.contentsOfDirectory(atPath: from) where LuskoRaycastPlanner.isCopied(name) {
            let src = from + "/" + name, dst = to + "/" + name
            var isDir: ObjCBool = false
            fm.fileExists(atPath: src, isDirectory: &isDir)
            if isDir.boolValue {
                try fm.createDirectory(atPath: dst, withIntermediateDirectories: true)
                try copyTree(src, to: dst)
            } else {
                try fm.copyItem(atPath: src, toPath: dst)
            }
        }
    }

    struct RunResult {
        var stdout = "", stderr = ""
        var exitCode: Int32?
        var timedOut = false
        var sawReady = false
    }

    /// One child process with a time limit. Output is read as it arrives so
    /// `ray develop`'s ready line can end the watcher early.
    private func run(_ step: LuskoRaycastStep, environment: [String: String], stopWhenReady: Bool) -> RunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: step.executable)
        process.arguments = step.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: step.workingDirectory)
        process.environment = environment
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let lock = NSLock()
        var result = RunResult()
        let exited = DispatchSemaphore(value: 0)
        let ready = DispatchSemaphore(value: 0)

        func append(_ data: Data, toStderr: Bool) {
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            lock.lock()
            if toStderr { result.stderr += text } else { result.stdout += text }
            let hit = stopWhenReady && !result.sawReady
                && LuskoRaycastOutput.containsReady(result.stdout + "\n" + result.stderr)
            if hit { result.sawReady = true }
            lock.unlock()
            if hit { ready.signal() }
        }
        outPipe.fileHandleForReading.readabilityHandler = { append($0.availableData, toStderr: false) }
        errPipe.fileHandleForReading.readabilityHandler = { append($0.availableData, toStderr: true) }
        process.terminationHandler = { _ in exited.signal() }

        do { try process.run() } catch {
            lock.lock(); result.stderr = "Could not start \(step.executable): \(error.localizedDescription)"; lock.unlock()
            return result
        }

        let deadline = DispatchTime.now() + step.timeout
        var stopped = false
        // Wait for whichever comes first: exit, ready, or the time limit.
        while true {
            if exited.wait(timeout: .now() + 0.1) == .success { break }
            if stopWhenReady, ready.wait(timeout: .now()) == .success { stopped = true; break }
            if DispatchTime.now() > deadline { lock.lock(); result.timedOut = true; lock.unlock(); stopped = true; break }
        }
        if stopped { killTree(process.processIdentifier); _ = exited.wait(timeout: .now() + 5) }
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        // Whatever the pipes still hold.
        append(outPipe.fileHandleForReading.availableData, toStderr: false)
        append(errPipe.fileHandleForReading.availableData, toStderr: true)
        lock.lock(); defer { lock.unlock() }
        result.exitCode = process.isRunning ? nil : process.terminationStatus
        return result
    }

    /// `npx` starts node children; ending only the parent would leave the
    /// watcher alive. Children first, then the parent.
    private func killTree(_ pid: Int32) {
        for child in children(of: pid) { killTree(child) }
        kill(pid, SIGTERM)
    }

    private func children(of pid: Int32) -> [Int32] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-P", String(pid)]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "").split(whereSeparator: \.isNewline)
            .compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }
}

// MARK: - Observable wrapper for the settings page

@MainActor
final class LuskoRaycastInstaller: ObservableObject {
    static let shared = LuskoRaycastInstaller()

    @Published private(set) var status: LuskoRaycastStatus = .notInstalled
    private let runner = LuskoRaycastRunner()
    private var running = false

    /// Bundled by Tools/lusko-raycast-bundle.sh into Contents/Resources/raycast-extension.
    static var bundledSource: String? {
        Bundle.main.resourceURL?.appendingPathComponent("raycast-extension").path
    }

    /// One automatic update attempt per launch; a failure then shows the
    /// ordinary Failed state with the button, not a retry loop.
    private var autoUpdateTried = false

    /// Re-reads Raycast/node/install state (hashing the bundled source), and
    /// brings an existing, out-of-date install current. Called at launch and
    /// when Settings opens.
    func refresh() {
        guard !running else { return }
        let runner = self.runner
        let source = Self.bundledSource
        let tried = autoUpdateTried
        Task.detached {
            let (s, action) = runner.syncPlan(source: source, alreadyTried: tried)
            await MainActor.run {
                guard !self.running else { return }
                self.status = s
                if action == .autoUpdate {
                    self.autoUpdateTried = true
                    self.install()
                }
            }
        }
    }

    func install() {
        guard !running, status.canStartInstall else { return }
        guard let source = Self.bundledSource else {
            status = .failed("The extension source is missing from this build of Lusko.")
            return
        }
        running = true
        status = .installing("Starting…")
        let runner = self.runner
        Task.detached {
            let outcome = runner.install(source: source) { label in
                Task { @MainActor in if LuskoRaycastInstaller.shared.running { LuskoRaycastInstaller.shared.status = .installing(label) } }
            }
            await MainActor.run {
                self.running = false
                switch outcome {
                case .installed(let path): self.status = .installed(path: path)
                case .failed(let message): self.status = .failed(message)
                }
            }
        }
    }

    func remove() {
        guard !running else { return }
        if let error = runner.remove() { status = .failed("Could not remove: \(error)") } else { refresh() }
    }
}
