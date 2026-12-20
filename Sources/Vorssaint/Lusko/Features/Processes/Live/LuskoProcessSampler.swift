// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §4: reads the machine. APP-ONLY (the test binary does not glob `Live/`). All the decisions
// are made by the pure files next to this one; this file only gathers facts and hands them over.
//
// WHAT A NORMAL USER CAN READ (measured on a real Mac, macOS 27.2): every process's pid, parent, uid, start time and
// program path. Footprint (`proc_pid_rusage`), argv and the responsible pid only for the user's OWN processes.
// Other users' footprints come from the setuid `top`, their command lines from the setuid `ps`, and every
// launchd job's label and plist from `launchctl print`, which needs no rights.
//
// CADENCE. One `sample()` is cheap (libproc, ~15 ms for 1,700 processes). The expensive reads are cached:
// `top` is run at most every 15 s (about one second of CPU each), the launchd lists every 30 s (sooner when a
// user process appears that no known job claims), job detail once per (label, pid), signatures once per path.
//
// NOT THREAD-SAFE: owned by one serial queue (`LuskoProcessesService`).

import AppKit
import Darwin
import Foundation
import Security

final class LuskoProcessSampler {
    static let topInterval: TimeInterval = 15
    static let launchdInterval: TimeInterval = 30

    private let uid = getuid()
    private var topCache: (at: Date, rows: [Int32: LuskoTopParser.Row])?
    private var gpuPrevious: (uptime: TimeInterval, totals: LuskoGPUUsage.Totals)?
    private var gpuPercents: [Int32: Double] = [:]
    private var gpuUtilization: Int?
    private var gpuReady = false
    private var topFailedAt: Date?
    private var launchd: (at: Date, jobs: [Int32: LuskoLaunchJob], loaded: [String: Int32?])?
    private var detailCache: [String: LuskoLaunchJob] = [:]
    private var commandLines: [LuskoProcessIdentity: String] = [:]
    private var psCache: (at: Date, rss: [Int32: UInt64], args: [Int32: String])?
    private var signatures: [String: LuskoCodeSignature?] = [:]
    private var appRefs: [LuskoProcessIdentity: LuskoAppRef?] = [:]

    /// Every job launchd listed at the last read: label -> pid (nil when loaded but idle).
    var loadedJobs: [String: Int32?] { launchd?.loaded ?? [:] }

    // MARK: Sampling

    /// - Parameter useTop: false takes a libproc-only sample (the menu panel's), which leaves other users'
    ///   processes without a figure rather than spend a second of CPU on them.
    func sample(useTop: Bool = true, now: Date = Date()) -> LuskoProcessesSnapshot {
        let raw = Self.listProcesses()
        let livePids = Set(raw.map(\.pid))
        // A libproc-only sample keeps what the last full one read for other users' processes.
        let topRows = useTop ? readTop(now: now) : topCache?.rows
        let top = topRows?.compactMapValues(\.bytes)
        let gpu = sampleGPU()
        let otherUserNeeds = raw.filter { $0.uid != uid && top?[$0.pid] == nil }
        let fallbackRSS = useTop && !otherUserNeeds.isEmpty ? psInfo(now: now, forced: true).rss : [:]
        let (jobs, listed, launchdOK) = launchdJobs(now: now, livePids: livePids, raw: raw)

        var facts: [LuskoProcessFacts] = []
        facts.reserveCapacity(raw.count)
        let currentApp = Bundle.main.bundleURL.path
        for entry in raw {
            let identity = LuskoProcessIdentity(pid: entry.pid, startMicros: entry.startMicros)
            let path = Self.path(of: entry.pid)
            let own = entry.uid == uid
            var footprint: UInt64?
            var approximate = false
            if own {
                footprint = Self.ownFootprint(pid: entry.pid) ?? top?[entry.pid]
            } else if let bytes = top?[entry.pid] {
                footprint = bytes
            } else if let kilobytes = fallbackRSS[entry.pid] {
                footprint = kilobytes * 1_024
                approximate = true
            }
            if entry.pid == 0 { footprint = footprint ?? top?[0] }

            let name = Self.displayName(entry, path: path)
            let app = own ? appRef(for: identity, currentApp: currentApp) : nil
            let command = commandLine(identity: identity, own: own, now: now)
            let hasLaunchJob = jobs[entry.pid].map { $0.type == .agent || $0.type == .daemon } ?? false
            let signature = needsSignature(path: path, app: app, hasLaunchJob: hasLaunchJob) ? signature(at: path) : nil
            facts.append(LuskoProcessFacts(identity: identity, ppid: entry.ppid, uid: entry.uid, name: name, path: path,
                                           commandLine: command, footprintBytes: footprint,
                                           footprintIsApproximate: approximate, responsibleApp: app, signature: signature,
                                           cpuPercent: topRows?[entry.pid]?.cpu, gpuPercent: gpu.ready ? (gpu.percents[entry.pid] ?? 0) : nil))
        }
        pruneCaches(livePids: Set(facts.map(\.identity)))

        let groups = LuskoProcessGrouping.group(facts, jobsByPid: jobs, currentUID: uid)
        return LuskoProcessesSnapshot(takenAt: now, groups: groups, totals: LuskoProcessTotals(facts),
                                      ledger: Self.readLedger(),
                                      usedFallbackMemory: useTop && top == nil && !fallbackRSS.isEmpty,
                                      launchdUnavailable: !launchdOK && listed.isEmpty,
                                      gpuUtilizationPercent: gpu.utilization)
    }

    // MARK: Process list

    struct RawProcess {
        let pid: Int32
        let ppid: Int32
        let uid: UInt32
        let startMicros: UInt64
        let comm: String
    }

    static func listProcesses() -> [RawProcess] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var capacity = size / stride + 64
        var buffer = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * stride
        // The table can grow between the two calls; retry once with room to spare.
        if sysctl(&mib, 3, &buffer, &size, nil, 0) != 0 {
            capacity *= 2
            buffer = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
            size = capacity * stride
            guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        }
        let count = size / stride
        var result: [RawProcess] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let info = buffer[index]
            let pid = info.kp_proc.p_pid
            guard info.kp_proc.p_stat != SZOMB else { continue }
            let start = UInt64(info.kp_proc.p_un.__p_starttime.tv_sec) &* 1_000_000
                &+ UInt64(info.kp_proc.p_un.__p_starttime.tv_usec)
            var comm = info.kp_proc.p_comm
            let name = withUnsafePointer(to: &comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            result.append(RawProcess(pid: pid, ppid: info.kp_eproc.e_ppid, uid: info.kp_eproc.e_ucred.cr_uid,
                                     startMicros: start, comm: name))
        }
        return result
    }

    /// The start time of whoever holds `pid` right now, from the same table the sampler reads (so it works for
    /// other users' processes too). Nil when no process holds it.
    static func currentStartMicros(pid: Int32) -> UInt64? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid,
              info.kp_proc.p_stat != SZOMB else { return nil }
        return UInt64(info.kp_proc.p_un.__p_starttime.tv_sec) &* 1_000_000
            &+ UInt64(info.kp_proc.p_un.__p_starttime.tv_usec)
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }

    private static func displayName(_ entry: RawProcess, path: String?) -> String {
        if let path {
            let last = (path as NSString).lastPathComponent
            if !last.isEmpty { return last }
        }
        return entry.comm.isEmpty ? "pid \(entry.pid)" : entry.comm
    }

    /// `phys_footprint`, readable only for the caller's own processes.
    private static func ownFootprint(pid: Int32) -> UInt64? {
        var info = rusage_info_current()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
            }
        }
        return status == 0 ? info.ri_phys_footprint : nil
    }

    // MARK: top and ps

    /// `top -l 2 -s 1`: two samples a second apart, because only the second one's `%CPU` is a real rate (the
    /// first has nothing earlier to compare with). The extra second is wall time on the sampler's own queue.
    private func readTop(now: Date) -> [Int32: LuskoTopParser.Row]? {
        if let cache = topCache, now.timeIntervalSince(cache.at) < Self.topInterval { return cache.rows }
        // After a failure wait a full interval before trying again, so a broken `top` costs nothing.
        if let failed = topFailedAt, now.timeIntervalSince(failed) < Self.topInterval { return topCache?.rows }
        let result = Shell.run("/usr/bin/top", ["-l", "2", "-s", "1", "-stats", "pid,cpu,mem"], timeout: 15, maxOutputBytes: 16 * 1_024 * 1_024)
        if result.status == 0, let parsed = LuskoTopParser.parseRows(result.output) {
            topCache = (now, parsed)
            topFailedAt = nil
            return parsed
        }
        topFailedAt = now
        return topCache?.rows
    }

    /// Per-process GPU % from the delta between this reading and the last one. Readings closer than half a
    /// second reuse the last answer, so a second sample straight after one does not turn into noise.
    private func sampleGPU() -> (percents: [Int32: Double], utilization: Int?, ready: Bool) {
        let uptime = ProcessInfo.processInfo.systemUptime
        if let previous = gpuPrevious, uptime - previous.uptime < 0.5 { return (gpuPercents, gpuUtilization, gpuReady) }
        guard let reading = LuskoGPUReader.read() else { return ([:], nil, false) }
        if let previous = gpuPrevious {
            gpuPercents = LuskoGPUUsage.percentages(previous: previous.totals, current: reading.totals,
                                                    elapsedSeconds: uptime - previous.uptime)
            gpuReady = true
        }
        gpuPrevious = (uptime, reading.totals)
        gpuUtilization = reading.deviceUtilization
        return (gpuPercents, gpuUtilization, gpuReady)
    }

    /// `ps -axo pid=,rss=,args=`: resident sizes (the stand-in when `top` fails) and other users' command lines.
    private func psInfo(now: Date, forced: Bool) -> (rss: [Int32: UInt64], args: [Int32: String]) {
        if let cache = psCache, now.timeIntervalSince(cache.at) < (forced ? 10 : Self.topInterval) {
            return (cache.rss, cache.args)
        }
        let result = Shell.run("/bin/ps", ["-axo", "pid=,rss=,args="], timeout: 8, maxOutputBytes: 16 * 1_024 * 1_024)
        var rss: [Int32: UInt64] = [:]
        var args: [Int32: String] = [:]
        if result.status == 0 {
            for line in result.output.split(whereSeparator: \.isNewline) {
                let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " })
                guard parts.count >= 2, let pid = Int32(parts[0]), let kilobytes = UInt64(parts[1]) else { continue }
                rss[pid] = kilobytes
                if parts.count == 3 { args[pid] = String(parts[2].prefix(600)) }
            }
        }
        psCache = (now, rss, args)
        return (rss, args)
    }

    private func commandLine(identity: LuskoProcessIdentity, own: Bool, now: Date) -> String? {
        if let cached = commandLines[identity] { return cached }
        let line: String?
        if own {
            line = LuskoProcessInspector.arguments(pid: identity.pid).map { String($0.joined(separator: " ").prefix(600)) }
        } else {
            // One `ps` for all of them, then cached per process: it only runs again for a process it has not seen.
            line = psInfo(now: now, forced: false).args[identity.pid]
        }
        if let line { commandLines[identity] = line }
        return line
    }

    // MARK: Apps and signatures

    private func appRef(for identity: LuskoProcessIdentity, currentApp: String) -> LuskoAppRef? {
        if let cached = appRefs[identity] { return cached }
        var ref: LuskoAppRef?
        if let app = ResponsibleProcess.regularAppOwner(of: identity.pid), let url = app.bundleURL {
            let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            ref = LuskoAppRef(name: name, bundleID: app.bundleIdentifier, bundlePath: url.path)
        }
        appRefs[identity] = ref
        return ref
    }

    /// Reading a signature costs a file read, so it is done only where a rule uses it: programs installed for all
    /// users (the vendor rule) and a launchd job's program (the label rule needs to know it is unsigned). Never
    /// for Apple's programs or an app's own processes.
    private func needsSignature(path: String?, app: LuskoAppRef?, hasLaunchJob: Bool) -> Bool {
        guard let path, app == nil, !LuskoProcessGrouping.isApplePath(path) else { return false }
        return hasLaunchJob || LuskoProcessGrouping.isInstalledForAllUsers(path)
    }

    private func signature(at path: String?) -> LuskoCodeSignature? {
        guard let path else { return nil }
        if let cached = signatures[path] { return cached }
        let result = Self.readSignature(path)
        signatures[path] = result
        return result
    }

    static func readSignature(_ path: String) -> LuskoCodeSignature? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        // Unsigned code (errSecCSUnsigned) is a normal answer, and it is a signature with nothing in it.
        guard SecCodeCopySigningInformation(code, flags, &infoRef) == errSecSuccess, let info = infoRef as? [String: Any] else {
            return LuskoCodeSignature(teamID: nil, organization: nil, isApple: false)
        }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        var organization: String?
        var apple = false
        if let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certificates.first,
           let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            organization = organizationName(fromCertificateSummary: summary)
            apple = summary.hasPrefix("Software Signing") || summary.hasPrefix("Apple ")
        }
        return LuskoCodeSignature(teamID: team, organization: organization, isApple: apple)
    }

    /// "Developer ID Application: Bitdefender SRL (GUNFMW623Y)" -> "Bitdefender SRL".
    static func organizationName(fromCertificateSummary summary: String) -> String? {
        var name = summary
        if let colon = name.range(of: ": ") { name = String(name[colon.upperBound...]) }
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) { name = String(name[..<open.lowerBound]) }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    // MARK: launchd

    private func launchdJobs(now: Date, livePids: Set<Int32>, raw: [RawProcess])
        -> (jobs: [Int32: LuskoLaunchJob], listed: [String: Int32?], ok: Bool) {
        let unclaimed = launchd.map { known in
            raw.contains { $0.ppid == 1 && $0.uid == uid && known.jobs[$0.pid] == nil && $0.startMicros > UInt64(known.at.timeIntervalSince1970 * 1_000_000) }
        } ?? true
        let age = launchd.map { now.timeIntervalSince($0.at) } ?? .infinity
        if age >= Self.launchdInterval || (unclaimed && age >= 5) {
            refreshLaunchd(now: now)
        }
        guard let launchd else { return ([:], [:], false) }
        // A job whose process has gone no longer maps anything.
        let jobs = launchd.jobs.filter { livePids.contains($0.key) }
        return (jobs, launchd.loaded, true)
    }

    private func refreshLaunchd(now: Date) {
        let domains: [(String, LuskoLaunchJob.Domain)] = [("system", .system), ("gui/\(uid)", .user)]
        var jobs: [Int32: LuskoLaunchJob] = [:]
        var loaded: [String: Int32?] = [:]
        var anyRead = false
        for (target, domain) in domains {
            let result = Shell.run("/bin/launchctl", ["print", target], timeout: 8, maxOutputBytes: 8 * 1_024 * 1_024)
            guard result.status == 0 else { continue }
            let entries = LuskoLaunchctlParser.parseServiceList(result.output)
            guard !entries.isEmpty else { continue }
            anyRead = true
            for entry in entries {
                loaded[entry.label] = .some(entry.pid)
                guard let pid = entry.pid else { continue }
                var job = detail(for: entry, target: target, domain: domain)
                job.pid = pid
                // The user domain wins over the system one for the same pid (they do not overlap in practice).
                if jobs[pid] == nil || domain == .user { jobs[pid] = job }
            }
        }
        if anyRead || launchd == nil { launchd = (now, jobs, loaded) }
        if !anyRead, var kept = launchd { kept.at = now; launchd = kept }
    }

    /// Detail is read for third-party jobs and app jobs only: Apple's own `com.apple.*` jobs (hundreds) get just
    /// their label and domain, which is all their origin needs.
    private func detail(for entry: LuskoLaunchctlListing, target: String, domain: LuskoLaunchJob.Domain) -> LuskoLaunchJob {
        let base = LuskoLaunchJob(label: entry.label, pid: entry.pid, domain: domain)
        guard !entry.label.hasPrefix("com.apple.") else { return base }
        let key = "\(target)/\(entry.label)#\(entry.pid ?? 0)"
        if let cached = detailCache[key] { return cached }
        let result = Shell.run("/bin/launchctl", ["print", "\(target)/\(entry.label)"], timeout: 5, maxOutputBytes: 1_024 * 1_024)
        var job = base
        if result.status == 0, let parsed = LuskoLaunchctlParser.parseServiceDetail(result.output, label: entry.label, domain: domain) {
            job = parsed
        }
        detailCache[key] = job
        return job
    }

    private func pruneCaches(livePids: Set<LuskoProcessIdentity>) {
        if commandLines.count > livePids.count * 2 { commandLines = commandLines.filter { livePids.contains($0.key) } }
        if appRefs.count > livePids.count * 2 { appRefs = appRefs.filter { livePids.contains($0.key) } }
        if detailCache.count > 2_000 { detailCache.removeAll() }
    }

    // MARK: Memory header

    static func readLedger() -> LuskoMemoryLedger? {
        guard let stats = VMStatisticsDecoder.read() else { return nil }
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 ? swap.xsu_used : nil
        return LuskoMemoryLedger.make(stats: stats, totalBytes: ProcessInfo.processInfo.physicalMemory,
                                      pageSize: UInt64(vm_kernel_page_size), swapUsedBytes: swapUsed)
    }
}
