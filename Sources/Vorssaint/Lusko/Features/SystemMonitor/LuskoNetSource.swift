// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer's sources: the two system commands, the reverse-DNS cache, and the snapshot that joins them.
// Nothing here runs on its own. The view asks for a snapshot once a second while it is on screen, so a closed view
// means no `netstat` child, no reverse lookup and no `nettop`. No root needed.
//
// Privacy contract (docs/PRIVACY.md, "Network Analyzer"): reverse DNS (PTR) only while the view is open, answers
// kept for ten minutes, at most four lookups at once, and the country from the table inside the app.
//
// Foundation-only.

import Darwin
import Foundation

// MARK: - Reverse DNS

/// One name Lusko resolved itself.
struct LuskoNetLookup: Equatable {
    let ip: String
    let name: String
    let at: TimeInterval
}

/// A reverse-DNS cache with a bounded worker pool: at most `maxInFlight` lookups run at once, each answer is kept for
/// `ttl`, and a name is asked for only when a snapshot wants it (so a closed view makes no lookups).
final class LuskoNetResolver {
    static let ttl: TimeInterval = 600
    static let maxInFlight = 4
    private static let recentCap = 40
    /// Bounds on what the resolver holds: expired answers are swept, then the oldest go; a full queue takes no more.
    static let cacheCap = 2000
    static let queueCap = 2000

    private let lock = NSLock()
    private var cache: [LuskoNetIP: (at: UInt64, name: String?)] = [:]
    private var queue: [LuskoNetIP] = []
    private var queued = Set<LuskoNetIP>()
    private var inflight = 0
    private var recentList: [LuskoNetLookup] = []
    private let ttlNanos: UInt64
    private let maxInFlight: Int
    private let lookup: (LuskoNetIP) -> String?

    init(ttl: TimeInterval = LuskoNetResolver.ttl, maxInFlight: Int = LuskoNetResolver.maxInFlight,
         lookup: @escaping (LuskoNetIP) -> String? = LuskoNetResolver.reverseLookup) {
        self.ttlNanos = UInt64(ttl * 1_000_000_000)
        self.maxInFlight = maxInFlight
        self.lookup = lookup
    }

    /// The cached name (nil while unknown, unresolvable or expired). An address with no fresh answer is queued.
    func name(_ ip: LuskoNetIP) -> String? {
        // Never resolve a non-public address: a lookup for a LAN, link-local or multicast address goes to mDNS and
        // makes macOS ask for Local Network access.
        if ip.isLocal { return nil }
        lock.lock()
        if let hit = cache[ip], DispatchTime.now().uptimeNanoseconds - hit.at < ttlNanos {
            lock.unlock()
            return hit.name
        }
        if queue.count < Self.queueCap, queued.insert(ip).inserted { queue.append(ip) }
        let start = inflight < maxInFlight
        if start { inflight += 1 }
        lock.unlock()
        if start { Thread.detachNewThread { [self] in work() } }
        return nil
    }

    private func work() {
        while true {
            lock.lock()
            guard !queue.isEmpty else {
                inflight -= 1
                lock.unlock()
                return
            }
            let ip = queue.removeFirst()
            lock.unlock()
            let resolved = lookup(ip)
            lock.lock()
            queued.remove(ip)
            if let resolved {
                recentList.insert(LuskoNetLookup(ip: ip.description, name: resolved, at: Date().timeIntervalSince1970), at: 0)
                if recentList.count > Self.recentCap { recentList.removeLast(recentList.count - Self.recentCap) }
            }
            let now = DispatchTime.now().uptimeNanoseconds
            cache[ip] = (now, resolved)
            if cache.count > Self.cacheCap {
                cache = cache.filter { now - $0.value.at < ttlNanos }
                if cache.count > Self.cacheCap {
                    for key in cache.sorted(by: { $0.value.at < $1.value.at }).prefix(cache.count - Self.cacheCap).map(\.key) {
                        cache[key] = nil
                    }
                }
            }
            lock.unlock()
        }
    }

    /// The names resolved so far, newest first.
    var recent: [LuskoNetLookup] {
        lock.lock()
        defer { lock.unlock() }
        return recentList
    }

    var cachedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.count
    }

    var inFlight: Int {
        lock.lock()
        defer { lock.unlock() }
        return inflight
    }

    /// `getnameinfo(NI_NAMEREQD)`: the PTR name, or nil. Blocks until the system resolver answers.
    static func reverseLookup(_ ip: LuskoNetIP) -> String? {
        if ip.isLocal { return nil }
        var host = [CChar](repeating: 0, count: 1025)
        let rc: Int32
        if ip.isV4 {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            withUnsafeMutableBytes(of: &sa.sin_addr) { $0.copyBytes(from: ip.bytes) }
            rc = withUnsafePointer(to: &sa) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
                }
            }
        } else {
            var sa = sockaddr_in6()
            sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa.sin6_family = sa_family_t(AF_INET6)
            withUnsafeMutableBytes(of: &sa.sin6_addr) { $0.copyBytes(from: ip.bytes) }
            rc = withUnsafePointer(to: &sa) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in6>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
                }
            }
        }
        guard rc == 0 else { return nil }
        var name = String(cString: host)
        while name.hasSuffix(".") { name.removeLast() }
        // A resolver that answers with the address itself named nothing.
        if name.isEmpty || LuskoNetIP(name) != nil { return nil }
        // A PTR record is set by whoever owns the address, so it can claim any name. Show it only when the name
        // resolves back to this address (forward-confirmed); otherwise the raw address stands.
        return forwardConfirms(name, ip) ? name : nil
    }

    /// True when `name` resolves (A/AAAA) to `ip`. Blocks until the system resolver answers.
    static func forwardConfirms(_ name: String, _ ip: LuskoNetIP) -> Bool {
        // A `.local` name is multicast DNS: resolving it touches the LAN and triggers the Local Network prompt.
        let lower = name.lowercased()
        if lower == "local" || lower.hasSuffix(".local") { return false }
        var hints = addrinfo()
        hints.ai_family = ip.isV4 ? AF_INET : AF_INET6
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &res) == 0, let first = res else { return false }
        defer { freeaddrinfo(first) }
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let ai = cur {
            if let sa = ai.pointee.ai_addr {
                let bytes: [UInt8]
                if ip.isV4, ai.pointee.ai_family == AF_INET {
                    bytes = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin_addr) { Array($0) } }
                } else if !ip.isV4, ai.pointee.ai_family == AF_INET6 {
                    bytes = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) } }
                } else { bytes = [] }
                if bytes == ip.bytes { return true }
            }
            cur = ai.pointee.ai_next
        }
        return false
    }
}

// MARK: - Commands

enum LuskoNetCommand {
    static let netstat = "/usr/sbin/netstat"
    static let nettop = "/usr/bin/nettop"
    static let childTimeout: TimeInterval = 5
    /// nettop needs about 5 to 6.5 seconds for one sample on a real Mac (`-s` and `-P` do not shorten it), so it gets its
    /// own limit well above that. The view asks for it off the poll path, so the wait never holds a snapshot back.
    static let nettopTimeout: TimeInterval = 20
    static let nettopMeasuredMaxSeconds: TimeInterval = 6.5

    private final class Expiry { var fired = false }

    /// Run a tool to completion under a time limit; the child is killed if the limit passes. Blocks the calling
    /// (background) thread. nil when the tool cannot run or times out.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        var data = Data()
        let reader = DispatchGroup()
        reader.enter()
        // Read while it runs: netstat prints far more than a pipe holds.
        DispatchQueue.global(qos: .utility).async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            reader.leave()
        }
        let expired = Expiry()
        let killer = DispatchWorkItem { if p.isRunning { expired.fired = true; p.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        reader.wait()
        p.waitUntilExit()
        killer.cancel()
        if expired.fired { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// `-l` keeps long IPv6 addresses whole (`-W` does not on current macOS, and the cut address would not parse).
    static func netstatArgs(_ family: String) -> [String] { ["-anvl", "-f", family] }
    static let nettopArgs = ["-L", "1", "-J", "bytes_in,bytes_out", "-x"]
}

// MARK: - Snapshot

struct LuskoNetSnapshot {
    var rows: [LuskoNetRow]
    var lookups: [LuskoNetLookup]
}

final class LuskoNetSource {
    static let shared = LuskoNetSource()

    private let resolver = LuskoNetResolver()

    /// One reading of the Mac's sockets, or nil when netstat did not answer. Call off the main thread.
    func snapshot() -> LuskoNetSnapshot? {
        var v4: String?, v6: String?
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            v4 = LuskoNetCommand.run(LuskoNetCommand.netstat, LuskoNetCommand.netstatArgs("inet"), timeout: LuskoNetCommand.childTimeout)
            group.leave()
        }
        v6 = LuskoNetCommand.run(LuskoNetCommand.netstat, LuskoNetCommand.netstatArgs("inet6"), timeout: LuskoNetCommand.childTimeout)
        group.wait()
        if v4 == nil && v6 == nil { return nil }
        let socks = LuskoNetParse.netstat(v4 ?? "") + LuskoNetParse.netstat(v6 ?? "")
        var rows = LuskoNetRows.rows(socks, locate: { LuskoNetGeo.locate($0) }, nameOf: { self.resolver.name($0) })
        Self.fullNames(&rows)
        return LuskoNetSnapshot(rows: rows, lookups: resolver.recent)
    }

    /// Per-process byte totals (one nettop sample takes about 5 s, hence the longer limit). Call off the main thread.
    func traffic() -> [LuskoNetTraffic]? {
        guard let text = LuskoNetCommand.run(LuskoNetCommand.nettop, LuskoNetCommand.nettopArgs, timeout: LuskoNetCommand.nettopTimeout) else { return nil }
        var t = LuskoNetParse.nettop(text)
        var names: [Int: String] = [:]
        for i in t.indices {
            t[i].process = Self.fullName(pid: t[i].pid, short: t[i].process, cache: &names)
        }
        return t
    }

    /// netstat and nettop print the kernel's 16-character `p_comm` ("com.apple.Safar"); replace it by the live
    /// process's own name, one lookup per pid.
    private static func fullNames(_ rows: inout [LuskoNetRow]) {
        var names: [Int: String] = [:]
        for i in rows.indices {
            rows[i].process = fullName(pid: rows[i].pid, short: rows[i].process, cache: &names)
        }
    }

    private static func fullName(pid: Int, short: String, cache: inout [Int: String]) -> String {
        if let hit = cache[pid] { return hit }
        var buffer = [CChar](repeating: 0, count: 64)
        let n = proc_name(Int32(pid), &buffer, UInt32(buffer.count))
        let full = n > 0 ? String(cString: buffer) : ""
        let name = full.count > short.count && full.hasPrefix(short) ? full : short
        cache[pid] = name
        return name
    }
}
