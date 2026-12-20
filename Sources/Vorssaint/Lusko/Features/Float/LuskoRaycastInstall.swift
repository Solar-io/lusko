// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Installing Float's Raycast extension from Settings. PURE half: where to look
// for node/npm/npx, the ordered steps, the status model and how to read the
// output of `ray develop`. The Process runner is Live/LuskoRaycastInstaller.swift.
//
// Nothing here touches the disk, the network or a process, and nothing runs
// until the user presses the button. No login shell is ever used: a GUI app's
// PATH is minimal, so tools are looked up in a fixed list of directories.

import CryptoKit
import Foundation

// MARK: - Status

enum LuskoRaycastStatus: Equatable {
    case raycastNotFound
    case nodeNotFound
    case notInstalled
    case installing(String)
    case installed(path: String)
    /// Installed, but the copy differs from the extension bundled with this Lusko.
    case outdated(path: String)
    case failed(String)

    /// Only a state with nothing running may start (or restart) an install.
    var canStartInstall: Bool {
        switch self {
        case .installing, .raycastNotFound, .nodeNotFound: return false
        case .notInstalled, .installed, .outdated, .failed: return true
        }
    }

    var isInstalled: Bool {
        switch self {
        case .installed, .outdated: return true
        default: return false
        }
    }

    var isOutdated: Bool {
        if case .outdated = self { return true }
        return false
    }
}

// MARK: - Tool discovery

enum LuskoRaycastTools {
    /// Search order. Homebrew first (the usual node on Apple silicon, then
    /// Intel), then version managers, then the system directory. `nvmVersions`
    /// are the directory names under ~/.nvm/versions/node; the newest version
    /// is searched first.
    static func searchDirs(home: String, nvmVersions: [String]) -> [String] {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        for version in nvmVersions.sorted(by: versionDescending) {
            dirs.append("\(home)/.nvm/versions/node/\(version)/bin")
        }
        dirs.append("\(home)/.volta/bin")
        dirs.append("/usr/bin")
        return dirs
    }

    /// "v20.11.0" before "v18.19.1", and v20 before v9 (numeric, not text).
    static func versionDescending(_ a: String, _ b: String) -> Bool {
        let pa = components(a), pb = components(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return a > b
    }

    private static func components(_ version: String) -> [Int] {
        version.drop(while: { $0 == "v" }).split(separator: ".").map { Int($0) ?? 0 }
    }

    /// First directory in `dirs` holding an executable `name`.
    static func find(_ name: String, in dirs: [String], isExecutable: (String) -> Bool) -> String? {
        for dir in dirs {
            let path = dir + "/" + name
            if isExecutable(path) { return path }
        }
        return nil
    }

    /// PATH for the child processes: the directory of the node we found goes
    /// first, so `npm` and `npx` (shell scripts with a `#!/usr/bin/env node`
    /// line) resolve the same node, then the rest of the search list.
    static func childPath(nodePath: String, dirs: [String]) -> String {
        var out: [String] = []
        let nodeDir = (nodePath as NSString).deletingLastPathComponent
        for dir in [nodeDir] + dirs + ["/bin", "/usr/sbin", "/sbin"] where !out.contains(dir) {
            out.append(dir)
        }
        return out.joined(separator: ":")
    }
}

// MARK: - Plan

struct LuskoRaycastStep: Equatable {
    enum Kind: Equatable { case copySource, npmInstall, rayDevelop }
    let kind: Kind
    /// Short text shown while the step runs.
    let label: String
    /// Empty for `copySource`, which the runner does in-process.
    let executable: String
    let arguments: [String]
    let workingDirectory: String
    /// Seconds. A step that has not ended by then is killed and the install fails.
    let timeout: TimeInterval
}

enum LuskoRaycastPlanner {
    static let npmInstallTimeout: TimeInterval = 180
    static let developTimeout: TimeInterval = 30
    static let copyTimeout: TimeInterval = 30

    /// The user-owned, stable copy Raycast keeps pointing at.
    static func installDirectory(home: String) -> String {
        "\(home)/Library/Application Support/Lusko/raycast-extension"
    }

    /// Locked, script-free, production-only install: `npm ci` follows
    /// package-lock.json exactly (and refuses to run if it is missing or out of
    /// step with package.json), lifecycle scripts never run, and devDependencies
    /// (eslint, prettier, typescript) are not fetched.
    static let npmCiArguments = ["ci", "--ignore-scripts", "--omit=dev", "--no-audit", "--no-fund"]

    /// `--no-install`: npx runs the locally installed `ray` or fails; it never
    /// downloads a package at run time.
    static let rayDevelopArguments = ["--no-install", "ray", "develop"]

    /// copy -> npm ci -> npx --no-install ray develop. `develop` is the watcher; the
    /// runner stops it as soon as `isReadyLine` matches (or at the ceiling,
    /// which is not a failure: killing it leaves the extension registered).
    static func steps(npm: String, npx: String, installDir: String) -> [LuskoRaycastStep] {
        [
            LuskoRaycastStep(kind: .copySource, label: "Copying the extension…", executable: "",
                             arguments: [], workingDirectory: installDir, timeout: copyTimeout),
            LuskoRaycastStep(kind: .npmInstall, label: "Installing the locked packages (npm ci)…", executable: npm,
                             arguments: npmCiArguments,
                             workingDirectory: installDir, timeout: npmInstallTimeout),
            LuskoRaycastStep(kind: .rayDevelop, label: "Registering with Raycast…", executable: npx,
                             arguments: rayDevelopArguments,
                             workingDirectory: installDir, timeout: developTimeout),
        ]
    }

    /// Files and folders of the bundled source that are never copied (the build
    /// excludes the same names when it bundles the source).
    static let excludedNames: Set<String> = ["node_modules", "dist", "tests", ".DS_Store"]

    static func isCopied(_ name: String) -> Bool { !excludedNames.contains(name) }

    /// What to show for the start state, from three facts.
    static func initialStatus(raycastFound: Bool, nodeFound: Bool, installedAt: String?,
                              outdated: Bool = false) -> LuskoRaycastStatus {
        if let installedAt { return outdated ? .outdated(path: installedAt) : .installed(path: installedAt) }
        if !raycastFound { return .raycastNotFound }
        if !nodeFound { return .nodeNotFound }
        return .notInstalled
    }
}

// MARK: - Freshness

/// Does the installed copy match the extension bundled with this Lusko? Compared
/// by content hash, never by mtime or version: an update ships new files without
/// necessarily bumping anything the copy records.
enum LuskoRaycastFreshness: Equatable {
    case notInstalled, current, stale

    /// `installedHash` is the hash recorded when the copy was made (nil for a
    /// copy made before hashes were recorded, which counts as stale). A nil
    /// `bundledHash` means the bundle could not be read: never touch the copy.
    static func evaluate(installed: Bool, installedHash: String?, bundledHash: String?) -> LuskoRaycastFreshness {
        guard installed else { return .notInstalled }
        guard let bundledHash else { return .current }
        return installedHash == bundledHash ? .current : .stale
    }
}

enum LuskoRaycastSyncAction: Equatable { case none, autoUpdate, showOutdated }

enum LuskoRaycastSync {
    /// Stale + Raycast and node present + no earlier automatic try this launch ->
    /// update now. Stale otherwise -> say so and offer the button. Anything that
    /// is not stale (including not installed) -> leave it alone.
    static func decide(_ freshness: LuskoRaycastFreshness, toolsAvailable: Bool,
                       alreadyTried: Bool) -> LuskoRaycastSyncAction {
        guard freshness == .stale else { return .none }
        return toolsAvailable && !alreadyTried ? .autoUpdate : .showOutdated
    }
}

enum LuskoRaycastFingerprint {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// One digest for a set of files: path and content hash pairs, sorted by path.
    static func combine(_ files: [(path: String, contentHash: String)]) -> String {
        let text = files.sorted { $0.path < $1.path }.map { "\($0.path)\t\($0.contentHash)" }.joined(separator: "\n")
        return sha256Hex(Data(text.utf8))
    }
}

// MARK: - Output

enum LuskoRaycastOutput {
    /// `ray develop` prints `ready  - built extension successfully` once the
    /// extension is built and registered. Terminal colour codes are ignored.
    static func isReadyLine(_ line: String) -> Bool {
        let clean = stripANSI(line).trimmingCharacters(in: .whitespaces).lowercased()
        return clean.hasPrefix("ready") && clean.contains("built extension successfully")
    }

    /// Does any line of `text` say ready?
    static func containsReady(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { isReadyLine(String($0)) }
    }

    static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }

    /// The text a failed step reports: its stderr (or stdout when stderr is
    /// empty), colour stripped, the LAST `maxLines` non-empty lines, capped in
    /// length. The real error is at the end of npm's output, not the start.
    static func failureMessage(stderr: String, stdout: String, exitCode: Int32?,
                               timedOut: Bool, step: String,
                               maxLines: Int = 8, maxChars: Int = 600) -> String {
        if timedOut { return "\(step) did not finish in time and was stopped." }
        let source = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stdout : stderr
        let lines = stripANSI(source).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let tail = lines.suffix(maxLines).joined(separator: "\n")
        let code = exitCode.map { " (exit \($0))" } ?? ""
        if tail.isEmpty { return "\(step) failed\(code) with no output." }
        let body = tail.count > maxChars ? "…" + String(tail.suffix(maxChars)) : tail
        return "\(step) failed\(code):\n\(body)"
    }
}
