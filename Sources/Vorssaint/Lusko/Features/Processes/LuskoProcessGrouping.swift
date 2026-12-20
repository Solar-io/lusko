// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §5: facts in, one row per app or vendor out. PURE and TEST-LINKED.
//
// The first matching rule places a process:
//   1. responsibleApp    the system names a regular app that answers for it (Brave's renderers and GPU helper)
//   2. jobLabel          a user-defined launchd job running an unsigned or ad-hoc program (a Homebrew python
//                        agent): grouped by the job's label, since ten `python3` are ten different things
//   3. insideAppBundle   the program lies inside an `.app`: the OUTERMOST one (nested helper apps do not count)
//   4. jobTiedToApp      the launchd job names a bundle, or its program lies in one
//   5. vendor            a non-Apple signature with a Team ID: one group per maker
//   6. macOS             an Apple program: one group
//   7. ancestor          the nearest placed parent (a shell's children); never a parent in the macOS group
//   8. standalone        its own group, one per executable
//
// Rule 2 sits before the bundle rule on purpose: Homebrew's Python is `Python.app`, and the bundle rule alone
// would pour every Python job on the machine into one "Python" row. The rule that placed a group is kept on
// it, so a surprising row can say why.

import Foundation

enum LuskoProcessGrouping {
    private struct Placement {
        var key: String
        var name: String
        var kind: LuskoGroupKind
        var rule: LuskoGroupRule
        var bundlePath: String?
    }

    static let applePrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/",
                                "/usr/lib/", "/Library/Apple/", "/Library/Developer/CommandLineTools/"]

    static func isApplePath(_ path: String?) -> Bool {
        guard let path else { return false }
        return applePrefixes.contains { path.hasPrefix($0) }
    }

    static func group(_ facts: [LuskoProcessFacts],
                      jobsByPid: [Int32: LuskoLaunchJob],
                      currentUID: UInt32) -> [LuskoProcessGroup] {
        let byPid = Dictionary(facts.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })

        var placements: [Int32: Placement] = [:]
        for process in facts {
            if let placement = place(process, job: jobsByPid[process.pid]) { placements[process.pid] = placement }
        }
        for process in facts where placements[process.pid] == nil {
            placements[process.pid] = ancestorPlacement(of: process, byPid: byPid, placements: placements)
                ?? standalone(process)
        }

        var buckets: [String: [LuskoProcessMember]] = [:]
        var order: [String: Placement] = [:]
        for process in facts {
            guard let placement = placements[process.pid] else { continue }
            let origin = LuskoProcessOriginClassifier.classify(process, job: jobsByPid[process.pid],
                                                               byPid: byPid, currentUID: currentUID)
            buckets[placement.key, default: []].append(LuskoProcessMember(facts: process, origin: origin))
            // The rule that placed the group is the one that placed its first non-adopted member.
            if order[placement.key] == nil || (order[placement.key]?.rule == .ancestor && placement.rule != .ancestor) {
                order[placement.key] = placement
            }
        }

        let groups = buckets.compactMap { key, members -> LuskoProcessGroup? in
            guard let placement = order[key] else { return nil }
            let sorted = members.sorted(by: memberOrder)
            return LuskoProcessGroup(id: key, name: displayName(placement, members: sorted), kind: placement.kind,
                                     rule: placement.rule, bundlePath: placement.bundlePath, members: sorted)
        }
        return disambiguated(groups).sorted {
            if $0.footprintBytes != $1.footprintBytes { return $0.footprintBytes > $1.footprintBytes }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Two different apps can share a name (a renamed copy of a browser): the one whose file name differs, or whose
    /// folder differs, says so, so the rows can be told apart.
    private static func disambiguated(_ groups: [LuskoProcessGroup]) -> [LuskoProcessGroup] {
        func fileName(_ group: LuskoProcessGroup) -> String {
            LuskoProcessOriginClassifier.appName(bundlePath: group.bundlePath) ?? group.name
        }
        let sameName = Dictionary(grouping: groups.filter { $0.kind == .app }, by: \.name).filter { $0.value.count > 1 }
        var renamed: [String: String] = [:]
        for (name, dupes) in sameName {
            let keepers = dupes.filter { fileName($0) == name }
            for group in dupes {
                if fileName(group) != name {
                    renamed[group.id] = "\(name) (\(fileName(group)))"
                } else if keepers.count > 1 {
                    renamed[group.id] = "\(name) (\(distinguishing(group, among: keepers)))"
                }
            }
        }
        return groups.map { group in
            guard let name = renamed[group.id] else { return group }
            return LuskoProcessGroup(id: group.id, name: name, kind: group.kind, rule: group.rule,
                                     bundlePath: group.bundlePath, members: group.members)
        }
    }

    /// The first folder in the bundle's path that differs from the other copies' ("python@3.12").
    private static func distinguishing(_ group: LuskoProcessGroup, among copies: [LuskoProcessGroup]) -> String {
        let parts = (group.bundlePath ?? "").split(separator: "/").map(String.init)
        let others = copies.filter { $0.id != group.id }.map { ($0.bundlePath ?? "").split(separator: "/").map(String.init) }
        for (index, part) in parts.enumerated() where others.contains(where: { index >= $0.count || $0[index] != part }) {
            return part
        }
        return parts.last ?? group.name
    }

    /// Footprint, largest first; unreadable last; pid breaks ties so the order is stable between samples.
    static func memberOrder(_ a: LuskoProcessMember, _ b: LuskoProcessMember) -> Bool {
        let x = a.facts.footprintBytes ?? 0, y = b.facts.footprintBytes ?? 0
        if x != y { return x > y }
        return a.facts.pid < b.facts.pid
    }

    // MARK: Rules

    private static func place(_ process: LuskoProcessFacts, job: LuskoLaunchJob?) -> Placement? {
        if let app = process.responsibleApp {
            return Placement(key: "app:\(app.bundlePath)", name: app.name, kind: .app, rule: .responsibleApp,
                             bundlePath: app.bundlePath)
        }
        if let job, isUserDefinedUnsignedJob(job, process: process) {
            return Placement(key: "job:\(job.label)", name: job.label, kind: .launchJob, rule: .jobLabel, bundlePath: nil)
        }
        if let bundle = process.path.flatMap(LuskoProcessOriginClassifier.bundleContaining) {
            return appPlacement(bundlePath: bundle, rule: .insideAppBundle)
        }
        if let job, let bundle = job.bundlePath ?? job.program.flatMap(LuskoProcessOriginClassifier.bundleContaining) {
            return appPlacement(bundlePath: bundle, rule: .jobTiedToApp)
        }
        if let signature = process.signature, !signature.isApple, let team = signature.teamID, isInstalledForAllUsers(process.path) {
            return Placement(key: "vendor:\(team)", name: signature.organization ?? team, kind: .vendor,
                             rule: .vendor, bundlePath: nil)
        }
        if process.signature?.isApple == true || isApplePath(process.path) {
            return Placement(key: "macos", name: LuskoProcessesStrings.macOSGroup, kind: .macOS, rule: .macOS,
                             bundlePath: nil)
        }
        return nil
    }

    /// Vendor grouping is for software installed machine-wide (`/Library/<Vendor>/`, system extensions, helper
    /// tools). A developer's own `node` or `claude` is signed too, but a signature says who built a program, not
    /// that its processes belong together, so those are grouped by program instead.
    static func isInstalledForAllUsers(_ path: String?) -> Bool {
        guard let path else { return false }
        return path.hasPrefix("/Library/") || path.hasPrefix("/usr/local/")
    }

    private static func isUserDefinedUnsignedJob(_ job: LuskoLaunchJob, process: LuskoProcessFacts) -> Bool {
        guard job.type == .agent || job.type == .daemon else { return false }
        if job.bundlePath != nil || job.bundleID != nil { return false }
        if let plist = job.plistPath, LuskoProcessOriginClassifier.bundleContaining(plist) != nil { return false }
        if isApplePath(process.path) || job.plistPath?.hasPrefix("/System/") == true { return false }
        if let signature = process.signature { return !signature.isApple && signature.teamID == nil }
        return true
    }

    private static func appPlacement(bundlePath: String, rule: LuskoGroupRule) -> Placement {
        Placement(key: "app:\(bundlePath)", name: LuskoProcessOriginClassifier.appName(bundlePath: bundlePath) ?? bundlePath,
                  kind: .app, rule: rule, bundlePath: bundlePath)
    }

    private static func ancestorPlacement(of process: LuskoProcessFacts,
                                          byPid: [Int32: LuskoProcessFacts],
                                          placements: [Int32: Placement]) -> Placement? {
        var seen: Set<Int32> = [process.pid]
        var next = process.ppid
        while next > 1, !seen.contains(next), let parent = byPid[next] {
            seen.insert(next)
            if let placed = placements[next] {
                guard placed.rule != .macOS else { return nil }
                var adopted = placed
                adopted.rule = .ancestor
                return adopted
            }
            next = parent.ppid
        }
        return nil
    }

    private static func standalone(_ process: LuskoProcessFacts) -> Placement {
        // A program named only by a version (a self-updating CLI keeps `.../ccd-cli/2.1.309`) is named by its folder too.
        var name = process.name
        if name.first?.isNumber == true, let path = process.path {
            let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            if !folder.isEmpty { name = "\(folder) \(name)" }
        }
        return Placement(key: "exe:\(process.path ?? process.name)#\(process.uid)", name: name, kind: .process,
                  rule: .standalone, bundlePath: nil)
    }

    /// An app group takes the system's name for the app when any member has it ("Brave Browser").
    private static func displayName(_ placement: Placement, members: [LuskoProcessMember]) -> String {
        if placement.kind == .app,
           let name = members.compactMap(\.facts.responsibleApp?.name).first { return name }
        return placement.name
    }
}
