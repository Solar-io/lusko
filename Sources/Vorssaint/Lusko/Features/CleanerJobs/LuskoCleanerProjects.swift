// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, project folders: folders a project's own tools can build again (dependencies, build output), found beside the
// project file that says so, in the include folders. A folder holding anything git tracks, or a repository of its own, is
// never offered; in a git project an unanswered git question means the same. Each goes to the Trash whole, after every
// check is made again. TEST-LINKED.

import Darwin
import Foundation

/// The git questions, answered without letting a repository's own settings run anything.
struct LuskoCleanerGit: Sendable {
    /// Real installs only: `/usr/bin/git` asks to install the developer tools when they are missing.
    var tool: String? = ["/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
                         "/opt/homebrew/bin/git", "/usr/local/bin/git"].first { FileManager.default.isExecutableFile(atPath: $0) }
    var timeout: TimeInterval = 10

    static let safety = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false"]

    private func run(_ folder: String, _ arguments: [String]) -> LuskoCleanerCommandResult? {
        guard let tool else { return nil }
        // A GIT_DIR left in the environment would answer for some other repository.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        return LuskoCleanerCommand.run(tool, Self.safety + ["-C", folder] + arguments, environment: environment, timeout: timeout)
    }

    /// Nil when git cannot say.
    func tracksFiles(in project: String, under name: String) -> Bool? {
        guard let result = run(project, ["--literal-pathspecs", "ls-files", "-z", "--", name]), result.status == 0 else { return nil }
        return !result.output.isEmpty
    }

    /// Nil when git cannot say.
    func ignores(in project: String, folder name: String) -> Bool? {
        guard let result = run(project, ["check-ignore", "-q", "--", name + "/"]) else { return nil }
        return result.status == 0 ? true : result.status == 1 ? false : nil
    }
}

struct LuskoCleanerProjects: LuskoCleanerSource {
    enum Kind: Equatable, Sendable { case node, swift, rust, pods, venv, generic }

    static let recentDays = 14.0
    private static let maxDepth = 40

    let job = LuskoCleanerJob.projects
    var home: String
    var git: LuskoCleanerGit
    var now: @Sendable () -> Date
    var language: AppLanguage

    init(home: String = NSHomeDirectory(), git: LuskoCleanerGit = LuskoCleanerGit(), language: AppLanguage = .enUS,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.home = FilerDiscovery.realPath(home)
        self.git = git
        self.language = language
        self.now = now
    }

    // MARK: Scan

    func scan(rules: LuskoCleanerRules, cancel: LuskoDUCancel,
              found: ([LuskoCleanerItem]) -> Void) -> LuskoCleanerJobState.Phase {
        LuskoCleanupThreads.forbidDownloads()
        // Where to look, whatever the types say: a whole folder is not narrowed by include types.
        let placed = LuskoCleanerRuleSet(LuskoCleanerRules(includeFolders: rules.includeFolders), home: home)
        var seen: Set<String> = []
        for root in placed.roots {
            guard let stat = LuskoCleanupStat.read(root), stat.isFolder else { continue }
            walk(root, depth: 0, device: stat.device, cancel: cancel) { item in
                guard let path = item.path, placed.includesFile(path + "/x"), seen.insert(path).inserted else { return }
                found([item])
            }
        }
        return .ready
    }

    private func walk(_ folder: String, depth: Int, device: Int64, cancel: LuskoDUCancel, offer: (LuskoCleanerItem) -> Void) {
        guard depth <= Self.maxDepth, !cancel.isCancelled, let names = Self.names(folder) else { return }
        for name in names.sorted() {
            if cancel.isCancelled { return }
            let path = folder + "/" + name
            if LuskoCleanupWalk.isMediaLibrary(path, home: home) { continue }
            guard let stat = LuskoCleanupStat.read(path), stat.isFolder, !stat.isPlaceholder, stat.device == device else { continue }
            let atHome = folder == home && LuskoCleanupWalk.skippedAtHome.contains(name.lowercased())
            if atHome { continue }
            if let kind = kind(of: name, at: path, in: folder), let bytes = qualifies(kind, path: path, cancel: cancel) {
                offer(item(path, project: folder, stat: stat, bytes: bytes))
                continue
            }
            if name.hasPrefix(".") || stat.isHidden || name == "node_modules" || LuskoCleanupGate.isPackage(path: path) { continue }
            walk(path, depth: depth + 1, device: device, cancel: cancel, offer: offer)
        }
    }

    private func item(_ path: String, project: String, stat: LuskoCleanupStat, bytes: Int64) -> LuskoCleanerItem {
        let changed = lastChange(of: project)
        let shown = project == home ? "~" : project.hasPrefix(home + "/") ? "~" + project.dropFirst(home.count) : project
        let name = (path as NSString).lastPathComponent
        var item = LuskoCleanerItem(id: path, job: .projects, section: shown,
                                    title: (project as NSString).lastPathComponent + "/" + name,
                                    detail: shown + "/" + name, path: path, identity: stat.identity, bytes: bytes, date: changed)
        if let changed, now().timeIntervalSince(changed) < Self.recentDays * 86_400 { item.marks.insert(.recentlyUsed) }
        return item
    }

    // MARK: What qualifies

    /// The kind the folder's name and its project file make it, or nil.
    func kind(of name: String, at path: String, in project: String) -> Kind? {
        func has(_ file: String) -> Bool { LuskoCleanupStat.read(project + "/" + file)?.isRegularFile == true }
        if LuskoCleanupStat.read(path + "/pyvenv.cfg")?.isRegularFile == true {
            let listed = Self.names(project) ?? []
            let written = has("pyproject.toml")
                || listed.contains { $0.hasPrefix("requirements") && $0.hasSuffix(".txt") && has($0) }
            return written ? .venv : nil
        }
        switch name {
        case "node_modules", ".next": return has("package.json") ? .node : nil
        case ".build": return has("Package.swift") ? .swift : nil
        case "target": return has("Cargo.toml") ? .rust : nil
        case "Pods": return has("Podfile") ? .pods : nil
        case "build", "dist": return .generic
        default: return nil
        }
    }

    /// The folder's size when it may be offered, or nil when it must be left alone.
    func qualifies(_ kind: Kind, path: String, cancel: LuskoDUCancel) -> Int64? {
        let project = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        // A link, or anything reached through one, is not the folder the name says.
        guard let stat = LuskoCleanupStat.read(path), stat.isFolder, !stat.isPlaceholder, stat.owner == getuid(),
              FilerDiscovery.realPath(project) == project else { return nil }
        if Self.isInRepository(project) {
            guard git.tracksFiles(in: project, under: name) == false else { return nil }
            if kind == .generic, git.ignores(in: project, folder: name) != true { return nil }
        } else if kind == .generic {
            // Nothing says a `build` or `dist` outside git can be made again.
            return nil
        }
        return Self.measure(path, kind: kind, device: stat.device, cancel: cancel)
    }

    static func isInRepository(_ folder: String) -> Bool {
        var at = folder
        while true {
            if FilerDiscovery.exists(at + "/.git") { return true }
            if at == "/" || at.isEmpty { return false }
            at = (at as NSString).deletingLastPathComponent
        }
    }

    /// Bytes that removing the folder frees: only files with one link, because pnpm shares them. Nil when it holds a
    /// repository (SwiftPM's own checkouts aside), another disk, or something that cannot be looked through.
    static func measure(_ root: String, kind: Kind, device: Int64, cancel: LuskoDUCancel) -> Int64? {
        var total: Int64 = 0
        var pending = [root]
        while let folder = pending.popLast() {
            guard !cancel.isCancelled, let names = names(folder) else { return nil }
            for name in names {
                let path = folder + "/" + name
                guard let stat = LuskoCleanupStat.read(path) else { return nil }
                if name == ".git", !(kind == .swift && path.hasPrefix(root + "/checkouts/")
                                     && folder.dropFirst(root.count + "/checkouts/".count).split(separator: "/").count == 1) {
                    return nil
                }
                if stat.isFolder {
                    guard stat.device == device else { return nil }
                    pending.append(path)
                } else if stat.links == 1 {
                    total += stat.allocated
                }
            }
        }
        return total
    }

    /// The newest change to the project's own files, rebuildable and hidden folders aside.
    private func lastChange(of project: String) -> Date? {
        var newest = 0
        var budget = 4_000
        var pending = [project]
        if let index = LuskoCleanupStat.read(project + "/.git/index") { newest = index.modifiedSeconds }
        let skipped: Set<String> = ["node_modules", "target", "Pods", "build", "dist"]
        while let folder = pending.popLast(), budget > 0 {
            for name in Self.names(folder) ?? [] where !name.hasPrefix(".") && !skipped.contains(name) {
                budget -= 1
                if budget <= 0 { break }
                guard let stat = LuskoCleanupStat.read(folder + "/" + name) else { continue }
                if stat.isRegularFile { newest = max(newest, stat.modifiedSeconds) }
                if stat.isFolder, LuskoCleanupStat.read(folder + "/" + name + "/pyvenv.cfg") == nil { pending.append(folder + "/" + name) }
            }
        }
        return newest > 0 ? Date(timeIntervalSince1970: Double(newest)) : nil
    }

    /// Every name in the folder, or nil when it cannot all be listed.
    static func names(_ folder: String) -> [String]? {
        guard let handle = opendir(folder) else { return nil }
        defer { closedir(handle) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(handle) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if name != ".", name != ".." { names.append(name) }
            errno = 0
        }
        return errno == 0 ? names : nil
    }

    // MARK: Clean

    func clean(_ items: [LuskoCleanerItem], mover: any LuskoCleanerMoving,
               progress: (Int) -> Void) -> LuskoCleanerPassResult {
        var result = LuskoCleanerPassResult(removed: 0, bytes: 0, left: [])
        let words = LuskoCleanupStrings.localized(language)
        for (index, item) in items.enumerated() {
            defer { progress(index + 1) }
            guard item.job == .projects, let path = item.path, let identity = item.identity else {
                result.left.append(.init(title: item.title, reason: words.leftNotOffered))
                continue
            }
            let reason = mover.trash(path, expected: identity, bytes: item.bytes) {
                let name = (path as NSString).lastPathComponent
                let project = (path as NSString).deletingLastPathComponent
                guard let kind = kind(of: name, at: path, in: project) else { return false }
                return qualifies(kind, path: path, cancel: LuskoDUCancel()) != nil
            }
            if let reason {
                result.left.append(.init(title: item.title, reason: reason))
            } else {
                result.removed += 1
                result.bytes += item.bytes
            }
        }
        return result
    }
}
