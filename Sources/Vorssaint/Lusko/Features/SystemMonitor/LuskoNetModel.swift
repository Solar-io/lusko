// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer's data model: netstat and nettop parsing, which addresses are local, the table rows and the
// pure view logic (counts, filter, sort, destinations, top talkers, the map's markers and zoom). Foundation-only, so
// the test binary drives the shipped code (`LuskoNetAnalyzerTests`).
//
// Ported from Nolvi's Network Analyzer (desktop/app/src-tauri/src/netstat.rs and app/public/js/app/net/model.js,
// Apache-2.0, https://github.com/Solar-io/nolvi). The notice ships in Resources/NetworkAnalyzer/NOTICES.txt.
//
// Sources, none of which needs root: `netstat -anv -f inet|inet6` lists every user's sockets with `process:pid`
// (libproc's per-fd info sees only the caller's own), and `nettop -L 1 -J bytes_in,bytes_out -x` gives per-process
// byte totals.

import Foundation

// MARK: - Addresses

/// An IPv4 or IPv6 address as raw bytes (4 or 16).
struct LuskoNetIP: Hashable, CustomStringConvertible {
    let bytes: [UInt8]

    init?(_ text: String) {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return
        }
        return nil
    }

    var isV4: Bool { bytes.count == 4 }

    var description: String {
        var buffer = [CChar](repeating: 0, count: 64)
        let family = isV4 ? AF_INET : AF_INET6
        let ok = bytes.withUnsafeBytes { inet_ntop(family, $0.baseAddress, &buffer, 64) } != nil
        return ok ? String(cString: buffer) : ""
    }

    var isLoopback: Bool {
        if isV4 { return bytes[0] == 127 }
        return bytes == [UInt8](repeating: 0, count: 15) + [1]
    }

    var isUnspecified: Bool { !bytes.contains { $0 != 0 } }

    /// An address on this Mac or its network: no country, no map point.
    /// Loopback, private, link-local, unspecified, broadcast, multicast, CGNAT (100.64/10, Tailscale), IPv6 unique
    /// local, IPv6 link-local, and an IPv4-mapped IPv6 address whose IPv4 is any of those.
    var isLocal: Bool {
        if isV4 {
            let o = bytes
            return o[0] == 127 || o[0] == 10 || (o[0] == 172 && (o[1] & 0xf0) == 16) || (o[0] == 192 && o[1] == 168)
                || (o[0] == 169 && o[1] == 254) || isUnspecified || o == [255, 255, 255, 255] || (o[0] & 0xf0) == 224
                || (o[0] == 100 && (o[1] & 0xc0) == 64)
        }
        let o = bytes
        if isLoopback || isUnspecified || o[0] == 0xff { return true }
        if (o[0] & 0xfe) == 0xfc { return true }
        if o[0] == 0xfe && (o[1] & 0xc0) == 0x80 { return true }
        if o[0..<10].allSatisfy({ $0 == 0 }) && o[10] == 0xff && o[11] == 0xff {
            return LuskoNetIP(bytes: Array(o[12..<16])).isLocal
        }
        return false
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }
}

/// One end of a socket: an address (nil = the wildcard) and a port (0 = none).
struct LuskoNetEndpoint: Equatable {
    let ip: LuskoNetIP?
    let port: UInt16
}

// MARK: - netstat

/// One socket as `netstat -anv` lists it.
struct LuskoNetSock: Equatable {
    let process: String
    let pid: Int
    let proto: String        // "tcp" | "udp"
    let local: LuskoNetIP?
    let lport: UInt16
    let remote: LuskoNetIP?
    let rport: UInt16
    let state: String        // "" for UDP
}

enum LuskoNetDirection: String, Equatable {
    case outgoing, incoming, listening

    var label: String {
        switch self {
        case .outgoing: return LuskoNetStrings.outgoing
        case .incoming: return LuskoNetStrings.incoming
        case .listening: return LuskoNetStrings.listening
        }
    }
}

enum LuskoNetParse {
    /// `192.168.1.5.52341`, `*.443`, `*.*`, `fe80::1%lo0.5353`, `2001:db8::1.443`. A wildcard host has no address.
    static func splitAddr(_ s: String) -> LuskoNetEndpoint? {
        guard let dot = s.lastIndex(of: ".") else { return nil }
        let host = String(s[..<dot])
        let portText = String(s[s.index(after: dot)...])
        let port: UInt16
        if portText == "*" { port = 0 } else if let p = UInt16(portText) { port = p } else { return nil }
        if host == "*" { return LuskoNetEndpoint(ip: nil, port: port) }
        let bare = host.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? host
        guard let ip = LuskoNetIP(bare) else { return nil }
        return LuskoNetEndpoint(ip: ip, port: port)
    }

    /// The `process:pid` token(s): the name may hold spaces ("Google Chrome H"), and the pid follows the LAST colon.
    private static func procPid(_ tokens: ArraySlice<Substring>) -> (String, Int)? {
        let joined = tokens.joined(separator: " ")
        guard let colon = joined.lastIndex(of: ":"), let pid = Int(joined[joined.index(after: colon)...]) else { return nil }
        return (String(joined[..<colon]), pid)
    }

    /// Parse `netstat -anv -f inet|inet6` output. Rows it cannot read are skipped. The columns are located by the
    /// header line: TCP rows carry a state token, UDP rows do not, and everything after `process:pid` is a fixed
    /// count of tokens.
    static func netstat(_ text: String) -> [LuskoNetSock] {
        var out: [LuskoNetSock] = []
        var tail: Int?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            // The second table ("Active Multipath Internet connections") lists the same flows again.
            if line.hasPrefix("Active Multipath") { break }
            let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if t.first == "Proto" {
                tail = t.firstIndex(of: "process:pid").map { t.count - $0 - 1 }
                continue
            }
            guard let first = t.first else { continue }
            let proto = first.hasPrefix("tcp") ? "tcp" : first.hasPrefix("udp") ? "udp" : ""
            guard !proto.isEmpty, t.count >= 7, let tail else { continue }
            guard let local = splitAddr(String(t[3])), let remote = splitAddr(String(t[4])) else { continue }
            let state = proto == "tcp" ? String(t[5]) : ""
            let pre = proto == "tcp" ? 10 : 9
            guard t.count >= pre + tail + 1 else { continue }
            guard let (process, pid) = procPid(t[pre..<(t.count - tail)]) else { continue }
            // A closed connection waiting out TIME_WAIT has lost its process (`:772`): nothing to attribute it to.
            if process.isEmpty { continue }
            out.append(LuskoNetSock(process: process, pid: pid, proto: proto, local: local.ip, lport: local.port,
                                    remote: remote.ip, rport: remote.port, state: state))
        }
        return out
    }

    /// Process rows look like `curl.3936,305249,576,`; the per-connection rows under them (`tcp4 1.2.3.4:5<->…`) are
    /// skipped, and a process that appears twice is summed.
    static func nettop(_ text: String) -> [LuskoNetTraffic] {
        var out: [LuskoNetTraffic] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 3, !f[0].isEmpty, !f[0].contains("<->") else { continue }
            guard let dot = f[0].lastIndex(of: "."), let pid = Int(f[0][f[0].index(after: dot)...]) else { continue }
            let process = String(f[0][..<dot])
            if process.isEmpty { continue }
            let bytesIn = UInt64(f[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let bytesOut = UInt64(f[2].trimmingCharacters(in: .whitespaces)) ?? 0
            if let i = out.firstIndex(where: { $0.pid == pid }) {
                out[i].bytesIn += bytesIn
                out[i].bytesOut += bytesOut
            } else {
                out.append(LuskoNetTraffic(process: process, pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
            }
        }
        return out
    }
}

/// One process's byte totals from nettop.
struct LuskoNetTraffic: Equatable {
    var process: String
    let pid: Int
    var bytesIn: UInt64
    var bytesOut: UInt64
}

// MARK: - Rows

/// One row of the table.
struct LuskoNetRow: Equatable {
    var process: String
    let pid: Int
    let proto: String
    let local: String
    let lport: UInt16
    let remote: String
    let rport: UInt16
    var state: String
    let dir: LuskoNetDirection
    /// "" = a local-network address, "ZZ" = the database does not know it, else ISO alpha-2.
    let country: String
    let name: String
    /// The city table's point for the remote address (rounded to half a degree), nil when it has none.
    var place: LuskoNetPlace?
    /// The network that announces the remote address (DB-IP ASN Lite); 0 and "" when unknown.
    var asn = 0
    var org = ""
    /// "Cloudflare", "Fastly"...: an anycast or CDN network, whose address the city table cannot place. "" otherwise.
    var anycast = ""
    /// False for a destination kept from history: its socket has closed.
    var live = true

    /// A stable identity for selection across polls.
    var key: String { "\(pid)|\(proto)|\(local)|\(lport)|\(remote)|\(rport)" }
    /// What a connection to the same place from the same process shares across sockets (the history's key).
    var destinationKey: String { "\(pid)|\(proto)|\(remote)|\(rport)" }
    /// A row whose address is on this Mac or its network (no country): drawn nowhere and not "unmapped".
    var isLocalRow: Bool { country.isEmpty }
}

/// A point on the map, at the table's half-degree resolution.
struct LuskoNetPlace: Hashable {
    let lat: Double
    let lon: Double
}

/// Everything the offline tables say about one public address.
struct LuskoNetLocation: Equatable {
    var country = "ZZ"
    var place: LuskoNetPlace?
    var asn = 0
    var org = ""
    var anycast = ""
}

enum LuskoNetRows {
    /// Outgoing / incoming / listening. TCP: LISTEN is listening; a connection whose local port is one of this Mac's
    /// listening ports is incoming; anything else is outgoing. UDP: a socket with no peer is listening (bound), one
    /// with a peer is outgoing.
    static func direction(_ s: LuskoNetSock, listenPorts: Set<UInt16>) -> LuskoNetDirection {
        if s.proto == "udp" { return s.remote == nil || s.rport == 0 ? .listening : .outgoing }
        if s.state == "LISTEN" { return .listening }
        return listenPorts.contains(s.lport) ? .incoming : .outgoing
    }

    /// Sockets to rows. `locate` answers for PUBLIC addresses only; `nameOf` is the resolver's cache.
    static func rows(_ socks: [LuskoNetSock], locate: (LuskoNetIP) -> LuskoNetLocation, nameOf: (LuskoNetIP) -> String?) -> [LuskoNetRow] {
        let listen = Set(socks.filter { $0.proto == "tcp" && $0.state == "LISTEN" }.map(\.lport))
        return socks.map { s in
            let dir = direction(s, listenPorts: listen)
            var remote = "", name = ""
            var loc: LuskoNetLocation?
            if dir != .listening, let ip = s.remote {
                remote = ip.description
                if !ip.isLocal {
                    loc = locate(ip)
                    name = nameOf(ip) ?? ""
                }
            }
            return LuskoNetRow(process: s.process, pid: s.pid, proto: s.proto, local: s.local?.description ?? "*",
                               lport: s.lport, remote: remote, rport: dir == .listening ? 0 : s.rport, state: s.state,
                               dir: dir, country: loc?.country ?? "", name: name, place: loc?.place, asn: loc?.asn ?? 0,
                               org: loc?.org ?? "", anycast: loc?.anycast ?? "")
        }
    }
}

// MARK: - View logic

struct LuskoNetSummary: Equatable {
    var connections = 0, outbound = 0, listening = 0, hubs = 0, countries = 0, unmapped = 0, processes = 0, anycast = 0
}

enum LuskoNetScope: String, CaseIterable, Identifiable {
    case all, local, external
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return LuskoNetStrings.scopeAll
        case .local: return LuskoNetStrings.scopeLocal
        case .external: return LuskoNetStrings.scopeExternal
        }
    }
}

enum LuskoNetColumn: String, CaseIterable {
    case process, remote, country, network, port, proto, dir, state
}

struct LuskoNetFilter: Equatable {
    var text = ""
    var unmappedOnly = false
    var process: Int?
    var scope: LuskoNetScope = .all
}

struct LuskoNetProcessEntry: Equatable {
    let pid: Int
    let process: String
    var connections: Int
    var listening: Int
}

struct LuskoNetTalker: Equatable {
    let process: String
    let pid: Int
    let total: UInt64
}

struct LuskoNetMarker: Equatable {
    let country: String
    let place: LuskoNetPlace
    let x: Double
    let y: Double
    var count: Int
    var live: Bool
}

enum LuskoNetLogic {
    /// A row with a remote end on the map: a real country with a city point, and not an anycast network (whose address
    /// the city table places wrongly: DB-IP files Cloudflare's blocks under Toronto).
    static func isMapped(_ r: LuskoNetRow) -> Bool {
        !r.country.isEmpty && r.country != "ZZ" && r.place != nil && r.anycast.isEmpty
    }

    /// The Country column: the country's name, or "Cloudflare (anycast)", never a country the data only guessed.
    static func countryLabel(_ r: LuskoNetRow) -> String {
        r.anycast.isEmpty ? countryName(r.country) : LuskoNetStrings.anycast(r.anycast)
    }

    /// The country's full name ("Germany"); the code when the system has no name for it.
    static func countryName(_ code: String) -> String {
        if code.isEmpty { return LuskoNetStrings.localNetwork }
        if code == "ZZ" { return LuskoNetStrings.unknown }
        return Locale(identifier: "en").localizedString(forRegionCode: code) ?? code
    }

    /// The count line: connections is every socket (listening included), outbound the rows this Mac opened, hubs the
    /// distinct remote addresses outside this Mac's network, countries the distinct mapped countries, unmapped the
    /// outside connections the map cannot place, processes the distinct pids.
    static func summarize(_ rows: [LuskoNetRow]) -> LuskoNetSummary {
        var s = LuskoNetSummary()
        var hubs = Set<String>(), countries = Set<String>(), pids = Set<Int>()
        for r in rows {
            pids.insert(r.pid)
            if r.dir == .listening { s.listening += 1; continue }
            if r.dir == .outgoing { s.outbound += 1 }
            if r.isLocalRow { continue }
            hubs.insert(r.remote)
            if isMapped(r) { countries.insert(r.country) } else { s.unmapped += 1; if !r.anycast.isEmpty { s.anycast += 1 } }
        }
        s.connections = rows.count
        s.hubs = hubs.count
        s.countries = countries.count
        s.processes = pids.count
        return s
    }

    /// "1 hub" / "4 hubs".
    static func countLabel(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// The Overview tiles, in order: Outbound, Listening, Countries, Hubs.
    static func overviewTiles(_ s: LuskoNetSummary) -> [(id: String, label: String, n: Int)] {
        [("outbound", LuskoNetStrings.outbound, s.outbound), ("listening", LuskoNetStrings.listening, s.listening),
         ("countries", LuskoNetStrings.countries, s.countries), ("hubs", LuskoNetStrings.hubs, s.hubs)]
    }

    /// Is this remote address on this Mac, on the LAN or on the user's own tailnet? Decided by the address alone, no
    /// lookups. `own` is the set of this Mac's own addresses. An empty address is a listening socket, which is this
    /// Mac's. An address that is not an address is not local.
    static func isLocalAddress(_ addr: String, own: Set<String> = []) -> Bool {
        let a = addr.trimmingCharacters(in: .whitespaces).lowercased()
        if a.isEmpty || a == "*" || own.contains(a) { return true }
        let bare = a.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? a
        return LuskoNetIP(bare)?.isLocal ?? false
    }

    /// This Mac's own addresses as seen in the rows' local ends.
    static func ownAddresses(_ rows: [LuskoNetRow]) -> Set<String> {
        Set(rows.map { $0.local.lowercased() }.filter { !$0.isEmpty && $0 != "*" })
    }

    /// Rows matching the filter box (process name, or a PID), the unmapped switch, one process and the scope. `text`
    /// is trimmed and case-folded; a digits-only query matches a PID that starts with it as well as names that
    /// contain it.
    static func filterRows(_ rows: [LuskoNetRow], _ f: LuskoNetFilter) -> [LuskoNetRow] {
        let own = f.scope == .all ? nil : ownAddresses(rows)
        let q = f.text.trimmingCharacters(in: .whitespaces).lowercased()
        let digits = !q.isEmpty && q.allSatisfy(\.isASCII) && q.allSatisfy(\.isNumber)
        return rows.filter { r in
            if let p = f.process, r.pid != p { return false }
            if let own, isLocalAddress(r.remote, own: own) != (f.scope == .local) { return false }
            if f.unmappedOnly, r.dir == .listening || r.isLocalRow || isMapped(r) { return false }
            if q.isEmpty { return true }
            return r.process.lowercased().contains(q) || (digits && String(r.pid).hasPrefix(q))
        }
    }

    /// The Network Processes list: one entry per process with its connection and listening counts, busiest first.
    static func processList(_ rows: [LuskoNetRow]) -> [LuskoNetProcessEntry] {
        var order: [Int] = []
        var by: [Int: LuskoNetProcessEntry] = [:]
        for r in rows {
            if by[r.pid] == nil {
                by[r.pid] = LuskoNetProcessEntry(pid: r.pid, process: r.process, connections: 0, listening: 0)
                order.append(r.pid)
            }
            if r.dir == .listening { by[r.pid]!.listening += 1 } else { by[r.pid]!.connections += 1 }
        }
        return order.compactMap { by[$0] }.sorted {
            if $0.connections != $1.connections { return $0.connections > $1.connections }
            if $0.listening != $1.listening { return $0.listening > $1.listening }
            let c = compare($0.process, $1.process)
            return c != 0 ? c < 0 : $0.pid < $1.pid
        }
    }

    /// -1, 0, 1: a case-insensitive name order (the web app's localeCompare).
    private static func compare(_ a: String, _ b: String, numeric: Bool = false) -> Int {
        let options: String.CompareOptions = numeric ? [.caseInsensitive, .numeric] : [.caseInsensitive]
        switch a.compare(b, options: options, locale: Locale(identifier: "en")) {
        case .orderedAscending: return -1
        case .orderedSame: return 0
        case .orderedDescending: return 1
        }
    }

    private static func byProcess(_ a: LuskoNetRow, _ b: LuskoNetRow) -> Int {
        let c = compare(a.process, b.process)
        return c != 0 ? c : (a.pid < b.pid ? -1 : a.pid > b.pid ? 1 : 0)
    }

    private static func order(_ a: LuskoNetRow, _ b: LuskoNetRow, _ col: LuskoNetColumn) -> Int {
        switch col {
        case .process: return byProcess(a, b)
        case .remote: return compare(a.name.isEmpty ? a.remote : a.name, b.name.isEmpty ? b.remote : b.name, numeric: true)
        case .country: return compare(countryLabel(a), countryLabel(b))
        case .network: return compare(a.org, b.org)
        case .port:
            let x = Int(a.rport != 0 ? a.rport : a.lport), y = Int(b.rport != 0 ? b.rport : b.lport)
            return x < y ? -1 : x > y ? 1 : 0
        case .proto: return compare(a.proto, b.proto)
        case .dir: return compare(a.dir.rawValue, b.dir.rawValue)
        case .state: return compare(a.state, b.state)
        }
    }

    /// Sort rows by a column; the process and pid, then the local port, break ties.
    static func sortRows(_ rows: [LuskoNetRow], by col: LuskoNetColumn = .process, descending: Bool = false) -> [LuskoNetRow] {
        let sorted = rows.enumerated().sorted { l, r in
            var c = order(l.element, r.element, col)
            if c == 0 { c = byProcess(l.element, r.element) }
            if c == 0 { c = l.element.lport < r.element.lport ? -1 : l.element.lport > r.element.lport ? 1 : 0 }
            if c == 0 { return l.offset < r.offset }
            return c < 0
        }.map(\.element)
        return descending ? sorted.reversed() : sorted
    }

    /// "Top Talkers": processes by bytes moved (in + out). A process with no bytes is left out.
    static func topTalkers(_ traffic: [LuskoNetTraffic], limit: Int = 5) -> [LuskoNetTalker] {
        traffic.map { LuskoNetTalker(process: $0.process, pid: $0.pid, total: $0.bytesIn &+ $0.bytesOut) }
            .filter { $0.total > 0 }
            .sorted {
                if $0.total != $1.total { return $0.total > $1.total }
                let c = compare($0.process, $1.process)
                return c != 0 ? c < 0 : $0.pid < $1.pid
            }
            .prefix(limit).map { $0 }
    }

    /// 1536 gives "2 KB", as Finder writes it.
    static func formatBytes(_ n: UInt64) -> String {
        if n == 0 { return "Zero bytes" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(clamping: n))
    }

    /// The row address: "host:port" with an IPv6 address bracketed.
    static func hostPort(_ addr: String, _ port: UInt16) -> String {
        if addr.isEmpty { return "" }
        let a = addr.contains(":") ? "[\(addr)]" : addr
        return port != 0 ? "\(a):\(port)" : a
    }

    // MARK: Map

    static let mapWidth = 360.0, mapHeight = 180.0

    /// Longitude and latitude to the 360 x 180 plane.
    static func project(lon: Double, lat: Double) -> (x: Double, y: Double) { (lon + 180, 90 - lat) }

    /// One marker per place (the city table's half-degree points), counting its connections; `live` when any of them is
    /// open now. Listening, local, anycast and unplaced rows draw nothing.
    static func mapMarkers(_ rows: [LuskoNetRow]) -> [LuskoNetMarker] {
        var by: [LuskoNetPlace: LuskoNetMarker] = [:]
        for r in rows where r.dir != .listening && isMapped(r) {
            guard let place = r.place else { continue }
            if var m = by[place] {
                m.count += 1
                m.live = m.live || r.live
                by[place] = m
            } else {
                let xy = project(lon: place.lon, lat: place.lat)
                by[place] = LuskoNetMarker(country: r.country, place: place, x: xy.x, y: xy.y, count: 1, live: r.live)
            }
        }
        return by.values.sorted {
            if $0.country != $1.country { return $0.country < $1.country }
            return $0.place.lat != $1.place.lat ? $0.place.lat < $1.place.lat : $0.place.lon < $1.place.lon
        }
    }
}

// MARK: - Zoom

/// The visible window of the map plane. The map shows latitudes 84 to -60 (Antarctica is not drawn).
struct LuskoNetViewRect: Equatable {
    var x: Double, y: Double, w: Double, h: Double

    static let box = LuskoNetViewRect(x: 0, y: 6, w: 360, h: 144)
    static let reset = box
    static let zoomMin = 1.0, zoomMax = 8.0

    /// Zoom by `factor` about the point (`fx`, `fy`), given as 0 to 1 fractions of the current view; clamped to the map.
    func zoomed(by factor: Double, fx: Double = 0.5, fy: Double = 0.5) -> LuskoNetViewRect {
        let z = min(Self.zoomMax, max(Self.zoomMin, (Self.box.w / w) * factor))
        let nw = Self.box.w / z, nh = Self.box.h / z
        return LuskoNetViewRect(x: x + fx * w - fx * nw, y: y + fy * h - fy * nh, w: nw, h: nh).clamped()
    }

    /// Pan by a fraction of the view.
    func panned(dx: Double, dy: Double) -> LuskoNetViewRect {
        LuskoNetViewRect(x: x + dx * w, y: y + dy * h, w: w, h: h).clamped()
    }

    func clamped() -> LuskoNetViewRect {
        let b = Self.box
        return LuskoNetViewRect(x: min(b.x + b.w - w, max(b.x, x)), y: min(b.y + b.h - h, max(b.y, y)), w: w, h: h)
    }
}

// MARK: - Destinations

/// "Recent Destinations": the remote addresses seen, newest first, kept for the view's life.
struct LuskoNetDestination: Equatable {
    let remote: String
    var name: String
    var country: String
    var process: String
    var rport: UInt16
    var first: TimeInterval
    var last: TimeInterval
}

final class LuskoNetDestinations {
    private var items: [String: LuskoNetDestination] = [:]
    private let cap: Int

    init(cap: Int = 200) { self.cap = cap }

    var count: Int { items.count }

    func seen(_ rows: [LuskoNetRow], at now: TimeInterval) {
        for r in rows where r.dir != .listening && !r.isLocalRow && !r.remote.isEmpty {
            let prev = items[r.remote]
            items[r.remote] = LuskoNetDestination(remote: r.remote, name: r.name.isEmpty ? (prev?.name ?? "") : r.name,
                                                  country: r.country, process: r.process, rport: r.rport,
                                                  first: prev?.first ?? now, last: now)
        }
        if items.count > cap {
            for k in items.sorted(by: { $0.value.last < $1.value.last }).prefix(items.count - cap).map(\.key) { items[k] = nil }
        }
    }

    func list(_ n: Int = 8) -> [LuskoNetDestination] {
        items.values.sorted { $0.first != $1.first ? $0.first > $1.first : $0.remote < $1.remote }.prefix(n).map { $0 }
    }
}

// MARK: - History

/// How far back the map and table reach. Memory only: nothing is written to disk.
enum LuskoNetWindow: Double, CaseIterable, Identifiable {
    case fiveMinutes = 300, hour = 3600, day = 86400
    var id: Double { rawValue }
    var label: String {
        switch self {
        case .fiveMinutes: return LuskoNetStrings.last5Minutes
        case .hour: return LuskoNetStrings.lastHour
        case .day: return LuskoNetStrings.last24Hours
        }
    }
}

/// The outside destinations seen over a window, one per process, protocol, address and port. A short-lived connection
/// (a CDN fetch, telemetry) is gone from `netstat` within a second, so the map and table draw this, not only the live
/// sockets. Kept in memory for the window and dropped after it; never persisted.
final class LuskoNetHistory {
    struct Entry {
        var row: LuskoNetRow
        var first: TimeInterval
        var last: TimeInterval
    }

    private var entries: [String: Entry] = [:]
    private let cap: Int

    init(cap: Int = 5000) { self.cap = cap }

    var count: Int { entries.count }

    /// Record a poll: every outside destination in `rows`, then drop what is older than `window`.
    func observe(_ rows: [LuskoNetRow], at now: TimeInterval, window: TimeInterval) {
        for r in rows where r.dir != .listening && !r.remote.isEmpty && !r.isLocalRow {
            let key = r.destinationKey
            var kept = r
            kept.live = false
            entries[key] = Entry(row: kept, first: entries[key]?.first ?? now, last: now)
        }
        prune(at: now, window: window)
        if entries.count > cap {
            for k in entries.sorted(by: { $0.value.last < $1.value.last }).prefix(entries.count - cap).map(\.key) { entries[k] = nil }
        }
    }

    func prune(at now: TimeInterval, window: TimeInterval) {
        for (k, e) in entries where now - e.last > window { entries[k] = nil }
    }

    /// The live rows, then the destinations whose sockets have closed (marked, and not live).
    func display(live: [LuskoNetRow], at now: TimeInterval, window: TimeInterval) -> [LuskoNetRow] {
        let open = Set(live.map(\.destinationKey))
        var kept: [Entry] = []
        for e in entries.values where now - e.last <= window && !open.contains(e.row.destinationKey) { kept.append(e) }
        kept.sort { (x: Entry, y: Entry) -> Bool in
            if x.last != y.last { return x.last > y.last }
            return x.row.key < y.row.key
        }
        var closed: [LuskoNetRow] = []
        for e in kept {
            var r = e.row
            r.state = LuskoNetStrings.closed
            r.live = false
            closed.append(r)
        }
        return live + closed
    }
}
