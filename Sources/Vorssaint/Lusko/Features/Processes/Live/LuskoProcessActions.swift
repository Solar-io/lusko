// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §8: quit and force kill. APP-ONLY. The destructive part of the module.
//
// EVERY KILL IS IDENTITY-CHECKED TWICE. `LuskoKillPlan` drops any row whose pid no longer belongs to the process
// the row showed (same pid AND same start time) or that is on the protected list. What is left is signalled
// through `KillProcessService`, which checks the start time again immediately before each signal. Processes of
// other users cannot be signalled by a normal user: for those one administrator prompt covers the batch, and
// the shell command re-checks each process's `ps` start time itself before it kills.

import AppKit
import Foundation

struct LuskoKillOutcome: Equatable, Sendable {
    var stopped: Int
    var stale: Int
    var protected: Int
    /// Targets still running after the attempt (permission refused, or the admin prompt was cancelled).
    var survivors: Int
}

@MainActor
enum LuskoProcessActions {
    static func isProtected(_ facts: LuskoProcessFacts) -> Bool {
        KillProcessService.isProtected(pid: facts.pid, name: facts.name, path: facts.path ?? "")
    }

    static func killPlan(for members: [LuskoProcessMember]) -> LuskoKillPlan {
        LuskoKillPlan.make(for: members,
                           currentStart: { LuskoProcessSampler.currentStartMicros(pid: $0) },
                           isProtected: { isProtected($0) })
    }

    // MARK: Quit

    /// The regular apps among these members, for a graceful quit.
    static func runningApps(in members: [LuskoProcessMember]) -> [NSRunningApplication] {
        members.compactMap { member -> NSRunningApplication? in
            guard let app = NSRunningApplication(processIdentifier: member.facts.pid),
                  app.activationPolicy == .regular, !app.isTerminated,
                  LuskoProcessSampler.currentStartMicros(pid: member.facts.pid) == member.facts.identity.startMicros
            else { return nil }
            return app
        }
    }

    @discardableResult
    static func quit(_ members: [LuskoProcessMember]) -> Int {
        let apps = runningApps(in: members)
        for app in apps { app.terminate() }
        return apps.count
    }

    // MARK: Force kill

    /// Force-kills what survives `killPlan`. `completion` runs on the main actor once the attempt is over.
    static func forceKill(_ members: [LuskoProcessMember], displayName: String,
                          completion: @escaping (LuskoKillOutcome) -> Void) {
        let plan = killPlan(for: members)
        guard !plan.targets.isEmpty else {
            completion(LuskoKillOutcome(stopped: 0, stale: plan.stale, protected: plan.protected, survivors: 0))
            return
        }
        let me = getuid()
        let own = plan.targets.filter { $0.uid == me }
        let others = plan.targets.filter { $0.uid != me }
        DispatchQueue.global(qos: .userInitiated).async {
            for target in own {
                KillProcessService.shared.kill(pid: target.identity.pid, name: target.name,
                                               startedAt: target.identity.startMicros, force: true)
            }
            if !others.isEmpty { killAsAdministrator(others, displayName: displayName) }
            // Long enough for the kernel to reap what was signalled.
            Thread.sleep(forTimeInterval: 0.7)
            let survivors = plan.targets.filter {
                LuskoProcessSampler.currentStartMicros(pid: $0.identity.pid) == $0.identity.startMicros
            }.count
            let outcome = LuskoKillOutcome(stopped: plan.targets.count - survivors, stale: plan.stale,
                                           protected: plan.protected, survivors: survivors)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// One prompt for every process that needs it. Each pid is killed only if `ps` still reports the start time
    /// it had when it was planned.
    private nonisolated static func killAsAdministrator(_ targets: [LuskoKillTarget], displayName: String) {
        var clauses: [String] = []
        for target in targets {
            let pid = target.identity.pid
            let result = Shell.run("/usr/bin/env", ["LC_ALL=C", "/bin/ps", "-p", String(pid), "-o", "lstart="])
            guard result.status == 0, let started = KillProcessSupport.normalizedStartDescription(result.output) else { continue }
            clauses.append("if [ \"$(LC_ALL=C /bin/ps -p \(pid) -o lstart= | /usr/bin/xargs)\" = '\(started)' ]; then /bin/kill -9 \(pid); fi")
        }
        guard !clauses.isEmpty else { return }
        let prompt = String(format: FeatureStrings.killProcess(L10n.shared.language).adminPromptFormat, displayName)
        _ = AdminShell.runSync(clauses.joined(separator: "; "), prompt: prompt)
    }
}
