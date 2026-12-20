// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §6: where a process starts from. PURE and TEST-LINKED.
//
// The answer comes from the launchd job that owns the pid (if any), then from the parent chain. A process
// whose parent exited and that no job claims is ORPHANED: the classic forgotten dev server. That claim is
// only made for the user's own processes, because only their launchd domain is fully visible without root;
// another user's unclaimed process is Unknown rather than wrongly Orphaned.

import Foundation

struct LuskoProcessOrigin: Equatable, Sendable {
    enum Kind: String, Sendable {
        case app, launchAgent, launchDaemon, registeredByApp, systemExtension, child, orphaned, launchdService, system, unknown
    }

    /// Whose folder a launchd plist lives in.
    enum Location: String, Sendable { case yours, allUsers, apple, none }

    var kind: Kind
    var label: String? = nil
    var plistPath: String? = nil
    var location: Location = .none
    /// For `.registeredByApp` and `.app`: the app's name when known.
    var appName: String? = nil
    /// Nearest parent first, ending before launchd: `["zsh", "Terminal"]`.
    var parentChain: [String] = []
    var startsAtLogin = false
    var restartsIfQuit = false

    static let unknown = LuskoProcessOrigin(kind: .unknown)
}

enum LuskoProcessOriginClassifier {
    /// - Parameters:
    ///   - job: the launchd job that owns this pid, when one does.
    ///   - byPid: every sampled process, for the parent chain.
    ///   - currentUID: the signed-in user; orphan claims are made for this user only.
    static func classify(_ facts: LuskoProcessFacts,
                         job: LuskoLaunchJob?,
                         byPid: [Int32: LuskoProcessFacts],
                         currentUID: UInt32) -> LuskoProcessOrigin {
        if let job { return fromJob(job, facts: facts) }
        let chain = parentChain(of: facts, byPid: byPid)
        if facts.ppid > 1, byPid[facts.ppid] != nil {
            return LuskoProcessOrigin(kind: .child, parentChain: chain)
        }
        if facts.ppid <= 1, facts.uid == currentUID, facts.pid > 1 {
            // launchd starts XPC services and helpers of apps and of macOS with no job of their own in the lists
            // read here. Those are not abandoned: only a program that belongs to neither is called Orphaned.
            let belongsToAnApp = facts.responsibleApp != nil
                || facts.path.flatMap(LuskoProcessOriginClassifier.bundleContaining) != nil
                || LuskoProcessGrouping.isApplePath(facts.path)
            return LuskoProcessOrigin(kind: belongsToAnApp ? .launchdService : .orphaned)
        }
        return .unknown
    }

    static func location(ofPlist path: String?) -> LuskoProcessOrigin.Location {
        guard let path else { return .none }
        if path.hasPrefix("/System/Library/") { return .apple }
        if path.hasPrefix("/Library/") { return .allUsers }
        if path.contains("/Library/Launch") { return .yours }
        return .none
    }

    private static func fromJob(_ job: LuskoLaunchJob, facts: LuskoProcessFacts) -> LuskoProcessOrigin {
        var origin = LuskoProcessOrigin(kind: .unknown, label: job.label, plistPath: job.plistPath,
                                        location: location(ofPlist: job.plistPath),
                                        startsAtLogin: job.runAtLoad, restartsIfQuit: job.keepAlive)
        let program = job.program ?? facts.path ?? ""
        if job.type == .app || job.label.hasPrefix("application.") {
            origin.kind = .app
            origin.appName = appName(bundlePath: job.bundlePath ?? bundleContaining(program))
            return origin
        }
        if program.hasPrefix("/Library/SystemExtensions/") {
            origin.kind = .systemExtension
            return origin
        }
        if let by = job.submittedBy {
            // `smd` is the service-management daemon: an app registered this item (SMAppService).
            if by.hasPrefix("smd") || job.bundlePath != nil || bundleContaining(program) != nil {
                origin.kind = .registeredByApp
                origin.appName = appName(bundlePath: job.bundlePath ?? bundleContaining(program))
            } else {
                origin.kind = .unknown
            }
            return origin
        }
        switch job.type {
        case .daemon:
            origin.kind = .launchDaemon
        case .agent:
            origin.kind = .launchAgent
        default:
            // The detail was not read (Apple's own jobs are not looked up one by one): the domain still says which.
            origin.kind = job.domain == .system ? .launchDaemon : .launchAgent
        }
        if bundleContaining(job.plistPath ?? "") != nil {
            origin.kind = .registeredByApp
            origin.appName = appName(bundlePath: bundleContaining(job.plistPath ?? ""))
        }
        return origin
    }

    private static func parentChain(of facts: LuskoProcessFacts, byPid: [Int32: LuskoProcessFacts]) -> [String] {
        var chain: [String] = []
        var seen: Set<Int32> = [facts.pid]
        var next = facts.ppid
        while next > 1, !seen.contains(next), let parent = byPid[next], chain.count < 6 {
            seen.insert(next)
            chain.append(parent.responsibleApp?.name ?? parent.name)
            next = parent.ppid
        }
        return chain
    }

    /// The outermost `.app` on `path`, or nil.
    static func bundleContaining(_ path: String) -> String? {
        if let range = path.range(of: ".app/") { return String(path[..<range.lowerBound]) + ".app" }
        return path.hasSuffix(".app") ? path : nil
    }

    static func appName(bundlePath: String?) -> String? {
        guard let bundlePath else { return nil }
        let last = (bundlePath as NSString).lastPathComponent
        return last.hasSuffix(".app") ? String(last.dropLast(4)) : last
    }
}
