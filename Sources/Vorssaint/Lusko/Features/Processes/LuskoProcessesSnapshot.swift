// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module: one finished sample, and its JSON form for `--processes-dump`. PURE and TEST-LINKED.

import Foundation

struct LuskoProcessesSnapshot: Equatable, Sendable {
    let takenAt: Date
    let groups: [LuskoProcessGroup]
    let totals: LuskoProcessTotals
    let ledger: LuskoMemoryLedger?
    /// `top` failed or did not parse, so other users' processes carry the `ps` resident size ("approximate").
    let usedFallbackMemory: Bool
    /// `launchctl` could not be read, so origins fall back to the parent chain.
    let launchdUnavailable: Bool
    /// How busy the whole GPU is (the accelerator's "Device Utilization %"), nil when there is no GPU reading.
    var gpuUtilizationPercent: Int? = nil

    static let empty = LuskoProcessesSnapshot(takenAt: .distantPast, groups: [], totals: LuskoProcessTotals([]),
                                              ledger: nil, usedFallbackMemory: false, launchdUnavailable: false)

    /// At least this much App and Compressed memory is in no process's footprint (see `LuskoMemoryLedger.heldByNoProcess`).
    var heldByNoProcessBytes: UInt64 { ledger?.heldByNoProcess(processFootprint: totals.footprintBytes) ?? 0 }

    var allMembers: [LuskoProcessMember] { groups.flatMap(\.members) }
}

enum LuskoProcessesDump {
    /// The grouped snapshot as pretty JSON: header numbers, then one object per group with its members.
    /// Command lines are cut short and never include launchd environments.
    static func json(_ snapshot: LuskoProcessesSnapshot, launchItems: [LuskoLaunchItem] = [], topCount: Int? = nil) -> String {
        var root: [String: Any] = [
            "takenAt": ISO8601DateFormatter().string(from: snapshot.takenAt),
            "processCount": snapshot.totals.processCount,
            "unreadableCount": snapshot.totals.unreadableCount,
            "approximateCount": snapshot.totals.approximateCount,
            "processFootprintBytes": snapshot.totals.footprintBytes,
            "groupCount": snapshot.groups.count,
            "usedFallbackMemory": snapshot.usedFallbackMemory,
            "launchdUnavailable": snapshot.launchdUnavailable,
            "cpuPercentTotal": snapshot.groups.reduce(0.0) { $0 + $1.cpuPercent },
        ]
        if let ledger = snapshot.ledger {
            var memory: [String: Any] = [
                "totalBytes": ledger.totalBytes, "usedBytes": ledger.usedBytes, "appBytes": ledger.appBytes,
                "wiredBytes": ledger.wiredBytes, "compressedBytes": ledger.compressedBytes,
                "tagStorageBytes": ledger.tagStorageBytes, "cachedFilesBytes": ledger.cachedBytes,
                "heldByNoProcessBytes": snapshot.heldByNoProcessBytes,
            ]
            if let swap = ledger.swapUsedBytes { memory["swapUsedBytes"] = swap }
            root["memory"] = memory
        }
        if let gpu = snapshot.gpuUtilizationPercent { root["gpuUtilizationPercent"] = gpu }
        let shown = topCount.map { Array(snapshot.groups.prefix($0)) } ?? snapshot.groups
        root["groups"] = shown.map(groupObject)
        if !launchItems.isEmpty { root["launchItems"] = launchItems.map(launchItemObject) }
        guard let data = try? JSONSerialization.data(withJSONObject: root,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func groupObject(_ group: LuskoProcessGroup) -> [String: Any] {
        var object: [String: Any] = [
            "name": group.name, "kind": group.kind.rawValue, "rule": group.rule.rawValue,
            "footprintBytes": group.footprintBytes, "processCount": group.processCount,
            "cpuPercent": group.cpuPercent, "gpuPercent": group.gpuPercent,
            "origin": originObject(group.origin),
            "members": group.members.map(memberObject),
        ]
        if let bundle = group.bundlePath { object["bundlePath"] = bundle }
        return object
    }

    private static func memberObject(_ member: LuskoProcessMember) -> [String: Any] {
        let facts = member.facts
        var object: [String: Any] = [
            "pid": facts.pid, "ppid": facts.ppid, "uid": facts.uid, "name": facts.name,
            "origin": originObject(member.origin),
        ]
        if let bytes = facts.footprintBytes { object["footprintBytes"] = bytes }
        if facts.footprintIsApproximate { object["approximate"] = true }
        if let cpu = facts.cpuPercent { object["cpuPercent"] = cpu }
        if let gpu = facts.gpuPercent { object["gpuPercent"] = gpu }
        if let path = facts.path { object["path"] = path }
        if let line = facts.commandLine { object["commandLine"] = String(line.prefix(300)) }
        return object
    }

    static func originObject(_ origin: LuskoProcessOrigin) -> [String: Any] {
        var object: [String: Any] = [
            "kind": origin.kind.rawValue, "summary": LuskoProcessesStrings.originSummary(origin),
            "startsAtLogin": origin.startsAtLogin, "restartsIfQuit": origin.restartsIfQuit,
        ]
        if let label = origin.label { object["label"] = label }
        if let plist = origin.plistPath { object["plist"] = plist }
        if origin.location != .none { object["location"] = origin.location.rawValue }
        if let app = origin.appName { object["app"] = app }
        if !origin.parentChain.isEmpty { object["parentChain"] = origin.parentChain }
        return object
    }

    private static func launchItemObject(_ item: LuskoLaunchItem) -> [String: Any] {
        var object: [String: Any] = [
            "label": item.label, "plist": item.plistPath, "scope": item.scope.rawValue,
            "running": item.isRunning, "loaded": item.isLoaded, "programMissing": item.programMissing,
            "runAtLoad": item.runAtLoad, "keepAlive": item.keepAlive, "disabled": item.disabledInPlist,
        ]
        if let program = item.program { object["program"] = program }
        if let owner = item.ownerApp { object["owner"] = owner }
        return object
    }
}
