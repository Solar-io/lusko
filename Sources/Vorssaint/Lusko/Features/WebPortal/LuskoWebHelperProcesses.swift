// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. Attribution of `com.apple.WebKit.WebContent` processes to the web app
// that caused them, so ARCH §7.5's requirement — "Settings shows live
// per-module memory … so the cost of `.always` is visible to the person
// choosing it" — is met rather than quietly dropped.
//
// A NOTE ON SCOPE, because the plan does not list this file.
// `docs/plans/VORSSAINT_BASE.md` §3.1 names seven files to port and §3.4
// declares `LuskoKit/Diagnostics/` dead, replaced by "upstream equivalents".
// There is no upstream equivalent: Vorssaint's `Services/Metrics` measures the
// MACHINE, not one feature's helper processes, and nothing in their tree
// attributes a process to a feature. §7.5 is a requirement solar.io wrote and only
// he may drop it, so the ledger is carried across into OUR directory instead —
// where it costs nothing on a rebase — rather than descoped. It is reported as
// a deviation in `docs/lusko/WPC-WEBPORTAL.md`.
//
// WHY ATTRIBUTION IS BY DIFFERENCE. A web view's helper is not a child of this
// process: macOS starts it through `launchd`, so its parent pid is 1 and there
// is no parentage to follow. No public API hands a framework object its
// helper's pid. So a claimant says "I am about to do something that may start a
// helper", the ledger remembers which helpers existed at that moment, and a
// helper that appears afterwards and belongs to nobody is attributed to the
// oldest waiting claim.

import Foundation
import Darwin

// MARK: - Reading the process table

/// Injectable so the ledger and the readout can be tested without a real
/// process table — and so a test can make a helper appear and vanish on
/// demand, which is not something you can ask the kernel for.
protocol LuskoHelperProcessInspecting: Sendable {
    /// Live processes whose executable path contains `pathFragment`.
    func liveProcesses(matching pathFragment: String) -> Set<pid_t>
    /// Resident size in bytes, or nil if the process is gone or unreadable.
    func residentBytes(of pid: pid_t) -> UInt64?
}

/// The real one: `libproc`, which is public SDK surface and needs no
/// entitlement for processes owned by the same user.
struct LuskoSystemHelperProcessInspector: LuskoHelperProcessInspecting {
    init() {}

    func liveProcesses(matching pathFragment: String) -> Set<pid_t> {
        var found: Set<pid_t> = []
        for pid in Self.allProcessIdentifiers() {
            guard let path = Self.executablePath(of: pid),
                  path.contains(pathFragment) else { continue }
            found.insert(pid)
        }
        return found
    }

    func residentBytes(of pid: pid_t) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let written = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard written == size else { return nil }
        return info.pti_resident_size
    }

    static func allProcessIdentifiers() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        // Headroom: the table can grow between the sizing call and the read.
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let written = proc_listallpids(&pids,
                                       Int32(pids.count * MemoryLayout<pid_t>.size))
        guard written > 0 else { return [] }
        return pids[0..<Int(written)].filter { $0 > 0 }
    }

    static func executablePath(of pid: pid_t) -> String? {
        // `PROC_PIDPATHINFO_MAXSIZE` is not imported into Swift (the macro is
        // marked unavailable), so its definition — `4 * MAXPATHLEN` — is
        // spelled out here rather than guessed at.
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let written = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard written > 0 else { return nil }
        return String(decoding: buffer[0..<Int(written)], as: UTF8.self)
    }
}

// MARK: - The ledger (pure)

/// Who owns which helper process. No syscalls, no clock, no AppKit: given the
/// same sequence of calls it produces the same answer, which is what makes the
/// attribution rule testable at all.
struct LuskoHelperProcessLedger: Sendable, Equatable {

    private struct Claim: Sendable, Equatable {
        let owner: String
        let baseline: Set<pid_t>
        let sequence: Int
    }

    private(set) var owners: [pid_t: String] = [:]
    private var claims: [Claim] = []
    private var nextSequence = 0

    init() {}

    /// A claimant is about to do something that may start a helper. Anything
    /// already running is explicitly NOT theirs.
    mutating func openClaim(for owner: String, candidates: Set<pid_t>) {
        closeClaim(for: owner)
        claims.append(Claim(owner: owner, baseline: candidates, sequence: nextSequence))
        nextSequence += 1
    }

    /// The claimant has let go. Its processes are released — they are on their
    /// way out, and holding the attribution would make a dead process look like
    /// live cost.
    mutating func closeClaim(for owner: String) {
        claims.removeAll { $0.owner == owner }
        owners = owners.filter { $0.value != owner }
    }

    func hasOpenClaim(for owner: String) -> Bool {
        claims.contains { $0.owner == owner }
    }

    /// Bring the ledger in line with what is actually running.
    ///
    /// Two rules, in order: a process that is gone is forgotten, and an unowned
    /// process is attributed to the oldest open claim that did not already see
    /// it and does not already hold one.
    mutating func reconcile(candidates: Set<pid_t>) {
        owners = owners.filter { candidates.contains($0.key) }

        // Sorted so the outcome does not depend on `Set` iteration order,
        // which is not stable between runs.
        for pid in candidates.sorted() where owners[pid] == nil {
            let waiting = claims
                .filter { !$0.baseline.contains(pid) }
                .filter { claim in !owners.values.contains(claim.owner) }
                .min { $0.sequence < $1.sequence }
            guard let waiting else { continue }
            owners[pid] = waiting.owner
        }
    }

    func processes(for owner: String) -> Set<pid_t> {
        Set(owners.filter { $0.value == owner }.keys)
    }
}

// MARK: - The arbiter (ledger + inspector + throttle)

/// One per group of claimants, so two web apps cannot attribute the same helper
/// to themselves. Owned by the portal service — deliberately not a singleton,
/// because a singleton would make the test for that impossible.
@MainActor
final class LuskoHelperProcessArbiter {

    private let inspector: any LuskoHelperProcessInspecting
    private let pathFragment: String
    private var ledger = LuskoHelperProcessLedger()
    private var lastSample: ContinuousClock.Instant?
    private let clock = ContinuousClock()

    /// Sampling walks the whole process table, so it is throttled: a settings
    /// pane redrawing at 60 Hz must not cost 1,700 syscalls a frame.
    let minimumSampleInterval: Duration

    init(inspector: any LuskoHelperProcessInspecting = LuskoSystemHelperProcessInspector(),
         pathFragment: String,
         minimumSampleInterval: Duration = .milliseconds(1500)) {
        self.inspector = inspector
        self.pathFragment = pathFragment
        self.minimumSampleInterval = minimumSampleInterval
    }

    func openClaim(for owner: String) {
        ledger.openClaim(for: owner,
                         candidates: inspector.liveProcesses(matching: pathFragment))
        lastSample = nil
    }

    func closeClaim(for owner: String) {
        ledger.closeClaim(for: owner)
        lastSample = nil
    }

    /// Re-reads the process table unless it was read very recently.
    func refresh(force: Bool = false) {
        if !force, let lastSample, clock.now - lastSample < minimumSampleInterval {
            return
        }
        ledger.reconcile(candidates: inspector.liveProcesses(matching: pathFragment))
        lastSample = clock.now
    }

    /// What `owner` is holding right now.
    ///
    /// `isHolding` is the claimant's own answer to "am I keeping something
    /// alive", which the arbiter cannot know and must not guess — it is what
    /// turns an unattributable helper into an honest "not measurable" instead
    /// of a false zero.
    func usage(for owner: String, isHolding: Bool) -> LuskoWebResourceUsage {
        let pids = ledger.processes(for: owner)
        guard !pids.isEmpty else {
            return isHolding ? .unattributed : .idle
        }
        var total: UInt64 = 0
        var counted = 0
        for pid in pids {
            guard let bytes = inspector.residentBytes(of: pid) else { continue }
            total += bytes
            counted += 1
        }
        guard counted > 0 else { return isHolding ? .unattributed : .idle }
        return LuskoWebResourceUsage(attribution: .measured,
                                     processCount: counted,
                                     residentBytes: total)
    }
}

// MARK: - What the settings pane renders

/// One web app's live cost (ARCH §7.5).
struct LuskoWebResourceUsage: Sendable, Equatable {

    /// Whether the number below means anything.
    ///
    /// `.unattributed` exists because the honest answer is sometimes "this web
    /// app is holding something and I could not work out which process it is" —
    /// a helper that already existed when the claim opened cannot be told apart
    /// from an unrelated one. Reporting that as 0 MB would be a readout that
    /// lies in exactly the direction that makes `.always` look free, which is
    /// the thing this readout exists to prevent.
    enum Attribution: Sendable, Equatable {
        case measured
        case unattributed
        case idle
    }

    let attribution: Attribution
    let processCount: Int
    let residentBytes: UInt64

    init(attribution: Attribution, processCount: Int, residentBytes: UInt64) {
        self.attribution = attribution
        self.processCount = processCount
        self.residentBytes = residentBytes
    }

    static let idle = LuskoWebResourceUsage(attribution: .idle, processCount: 0,
                                            residentBytes: 0)
    static let unattributed = LuskoWebResourceUsage(attribution: .unattributed,
                                                    processCount: 0, residentBytes: 0)

    /// Deliberately not `ByteCountFormatter`, whose output varies with far more
    /// than the locale. The decimal separator still follows the reader's region
    /// through `MetricFormat.locale` — upstream's single knob for exactly this,
    /// and the one their repository test insists every on-screen decimal names.
    /// A test pins that knob rather than hoping the machine is American.
    var formattedResident: String {
        let megabytes = Double(residentBytes) / 1_048_576
        if megabytes >= 1024 {
            return String(format: "%.1f GB", locale: MetricFormat.locale,
                          megabytes / 1024)
        }
        return "\(Int(megabytes.rounded())) MB"
    }

    /// One line for the settings row. Never blank — "no text at all" is what a
    /// missing case looks like on screen.
    var summary: String {
        switch attribution {
        case .idle:
            return LuskoToolWords.text("Not running — no memory held")
        case .unattributed:
            return LuskoToolWords.text("Running, memory not attributable")
        case .measured:
            let processes = processCount == 1 ? LuskoToolWords.text("1 process") : String(format: LuskoToolWords.text("%@ processes"), "\(processCount)")
            return "\(formattedResident) · \(processes)"
        }
    }

    /// Aggregate, for the footprint line. Two `.measured` usages add up; an
    /// aggregate containing anything unattributable says so rather than
    /// reporting a total it cannot stand behind.
    static func total(of usages: [LuskoWebResourceUsage]) -> LuskoWebResourceUsage {
        let measured = usages.filter { $0.attribution == .measured }
        guard !measured.isEmpty else {
            return usages.contains { $0.attribution == .unattributed }
                ? .unattributed : .idle
        }
        return LuskoWebResourceUsage(
            attribution: .measured,
            processCount: measured.reduce(0) { $0 + $1.processCount },
            residentBytes: measured.reduce(0) { $0 + $1.residentBytes })
    }
}
