// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module (docs/lusko/PROCESSES_MODULE_PLAN.md §4-§6). The value types every other file in this
// module speaks. TEST-LINKED: Foundation only, so grouping, origin and the kill check run in the unit tests
// exactly as they ship.
//
// A process is identified by (pid, start time), never by pid alone: a pid is reused, and a kill confirmed
// from an old row must not land on whatever got the pid next.

import Foundation

struct LuskoProcessIdentity: Hashable, Codable, Sendable {
    let pid: Int32
    /// Kernel start time in microseconds (the same number `KillProcessService` compares).
    let startMicros: UInt64
}

/// An app a process answers to: from the responsibility API (rule 1) or from the bundle the program sits in.
struct LuskoAppRef: Equatable, Hashable, Sendable {
    let name: String
    let bundleID: String?
    let bundlePath: String
}

/// What the code signature says about a program's maker. Read from the file, never from the running process.
struct LuskoCodeSignature: Equatable, Sendable {
    let teamID: String?
    let organization: String?
    let isApple: Bool
}

struct LuskoProcessFacts: Equatable, Sendable {
    let identity: LuskoProcessIdentity
    let ppid: Int32
    let uid: UInt32
    /// Short name: the executable's file name, or the kernel's name for it.
    let name: String
    let path: String?
    let commandLine: String?
    /// `phys_footprint` in bytes: Activity Monitor's Memory column. Nil when no source could read it.
    let footprintBytes: UInt64?
    /// True when the figure is a stand-in (the `ps` resident size) because `top` failed.
    let footprintIsApproximate: Bool
    /// The regular app the system holds responsible, own-user processes only.
    let responsibleApp: LuskoAppRef?
    let signature: LuskoCodeSignature?
    /// Percent of one core over the last sample window (`top`), nil when unread.
    let cpuPercent: Double?
    /// Percent of GPU time over the last two IORegistry readings, nil until there are two.
    let gpuPercent: Double?

    init(identity: LuskoProcessIdentity, ppid: Int32, uid: UInt32, name: String, path: String? = nil,
         commandLine: String? = nil, footprintBytes: UInt64? = nil, footprintIsApproximate: Bool = false,
         responsibleApp: LuskoAppRef? = nil, signature: LuskoCodeSignature? = nil,
         cpuPercent: Double? = nil, gpuPercent: Double? = nil) {
        self.identity = identity
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.path = path
        self.commandLine = commandLine
        self.footprintBytes = footprintBytes
        self.footprintIsApproximate = footprintIsApproximate
        self.responsibleApp = responsibleApp
        self.signature = signature
        self.cpuPercent = cpuPercent
        self.gpuPercent = gpuPercent
    }

    var pid: Int32 { identity.pid }
}

/// One launchd job as `launchctl print` shows it. Every field but the label is optional: the format is not API,
/// and a missing field must degrade the answer, not break the list.
struct LuskoLaunchJob: Equatable, Sendable {
    enum Domain: String, Sendable { case user, system }
    enum JobType: String, Sendable { case agent, daemon, app, submitted, other }

    var label: String
    var pid: Int32?
    var domain: Domain
    var type: JobType = .other
    var plistPath: String?
    /// "runningboardd.178" from `(submitted by runningboardd.178)`.
    var submittedBy: String?
    var program: String?
    var bundleID: String?
    var bundlePath: String?
    var keepAlive = false
    var runAtLoad = false
}

enum LuskoGroupRule: String, Equatable, Sendable {
    case responsibleApp, insideAppBundle, jobTiedToApp, vendor, jobLabel, macOS, ancestor, standalone
}

enum LuskoGroupKind: String, Equatable, Sendable {
    case app, vendor, launchJob, macOS, process
}

struct LuskoProcessMember: Equatable, Sendable, Identifiable {
    let facts: LuskoProcessFacts
    let origin: LuskoProcessOrigin
    var id: LuskoProcessIdentity { facts.identity }
}

struct LuskoProcessGroup: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let kind: LuskoGroupKind
    let rule: LuskoGroupRule
    /// The `.app` for an app group, for the icon and "Reveal".
    let bundlePath: String?
    /// Largest footprint first.
    let members: [LuskoProcessMember]

    /// The macOS row is hundreds of system processes; killing them together takes the session down with them.
    var allowsGroupKill: Bool { kind != .macOS }

    /// The member whose origin speaks for the group: the largest one that no other member started (the app's
    /// main process, a daemon), else simply the largest.
    var lead: LuskoProcessMember? {
        let pids = Set(members.map(\.facts.pid))
        return members.first { !pids.contains($0.facts.ppid) } ?? members.first
    }
    var footprintBytes: UInt64 { members.reduce(0) { $0 &+ ($1.facts.footprintBytes ?? 0) } }
    /// Sum of the members, percent of one core (can pass 100).
    var cpuPercent: Double { members.reduce(0) { $0 + ($1.facts.cpuPercent ?? 0) } }
    var gpuPercent: Double { members.reduce(0) { $0 + ($1.facts.gpuPercent ?? 0) } }
    var hasCPUReading: Bool { members.contains { $0.facts.cpuPercent != nil } }
    var hasGPUReading: Bool { members.contains { $0.facts.gpuPercent != nil } }
    var processCount: Int { members.count }
    var unreadableCount: Int { members.filter { $0.facts.footprintBytes == nil }.count }
    var hasApproximateMemory: Bool { members.contains { $0.facts.footprintIsApproximate } }
    var origin: LuskoProcessOrigin {
        kind == .macOS ? LuskoProcessOrigin(kind: .system) : (lead?.origin ?? .unknown)
    }
    var users: [UInt32] { Array(Set(members.map(\.facts.uid))).sorted() }
}
