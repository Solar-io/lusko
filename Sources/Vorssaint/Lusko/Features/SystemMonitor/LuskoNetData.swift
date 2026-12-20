// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer's bundled data: the country table and the world map. Both ship inside the app
// (Resources/NetworkAnalyzer/), so a country is found on this Mac and no address is sent anywhere for it.
//
//  - `dbip-city.bin` and `dbip-asn.bin`: the DB-IP Lite "IP to City" and "IP to ASN" range tables (CC BY 4.0, IP
//    Geolocation by DB-IP), built by Tools/lusko-build-net-geo.py, which documents the layout. The city table keeps a
//    country and a point rounded to half a degree; the ASN table the network's number and name. Both are deflated and
//    inflated on first use.
//  - `world.json`: the country outlines on a 360 x 180 plane (x = longitude + 180, y = 90 - latitude) and each
//    country's label point, built from Natural Earth (public domain).
//
// Foundation-only.

import Compression
import Foundation

enum LuskoNetResources {
    /// Where the bundled data lives: the app's Resources, else `Resources/NetworkAnalyzer` under the working directory
    /// (the test binary and a bare `swiftc` build run from the repository).
    static func url(_ name: String) -> URL? {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("NetworkAnalyzer/\(name)")) }
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/NetworkAnalyzer/\(name)"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

// MARK: - Compressed tables

enum LuskoNetPacked {
    /// "magic, u8 version, u32 payload length, raw DEFLATE payload" (Tools/lusko-build-net-geo.py), inflated. A damaged
    /// or truncated table is refused (nil), never read past its end.
    static func inflate(_ data: Data, magic: String) -> [UInt8]? {
        let b = [UInt8](data)
        guard b.count > 9, Array(b[0..<4]) == Array(magic.utf8), b[4] == 1 else { return nil }
        let length = b[5..<9].reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length < 1 << 30 else { return nil }
        var out = [UInt8](repeating: 0, count: length)
        let n = b.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, length, src.baseAddress! + 9, b.count - 9, nil, COMPRESSION_ZLIB)
            }
        }
        return n == length ? out : nil
    }

    static func be(_ b: [UInt8], _ at: Int, _ count: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<count { v = v << 8 | UInt64(b[at + i]) }
        return v
    }

    /// The index of the row covering `key`: the last row whose start is at or below it. Rows are `stride` bytes, the
    /// start being the first `keyBytes`, sorted by start; each runs to the next row's start.
    static func row(_ b: [UInt8], in range: Range<Int>, stride: Int, keyBytes: Int, key: UInt64) -> Int? {
        var lo = 0, hi = range.count / stride
        while lo < hi {
            let mid = (lo + hi) / 2
            if be(b, range.lowerBound + mid * stride, keyBytes) <= key { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : range.lowerBound + (lo - 1) * stride
    }

    /// What an address is looked up by: the 32 bits of an IPv4 address, the first 64 of an IPv6 one.
    static func key(_ ip: LuskoNetIP) -> UInt64 { ip.bytes.prefix(ip.isV4 ? 4 : 8).reduce(0) { $0 << 8 | UInt64($1) } }
}

// MARK: - City table

/// DB-IP Lite "IP to City" reduced to a country and a point rounded to half a degree (about 55 km). The table is built
/// offline, ships inside the app and is inflated on first use; no lookup leaves the Mac.
final class LuskoNetCityTable {
    private let bytes: [UInt8]
    private let codes: [String]
    private let points: Int          // offset of the point records
    private let pointCount: Int
    private let v4: Range<Int>
    private let v6: Range<Int>

    static let shared: LuskoNetCityTable? = LuskoNetResources.url("dbip-city.bin")
        .flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
        .flatMap { LuskoNetCityTable(data: $0) }

    init?(data: Data) {
        guard let b = LuskoNetPacked.inflate(data, magic: "TGC1"), b.count >= 2 else { return nil }
        let nc = Int(LuskoNetPacked.be(b, 0, 2))
        var o = 2
        guard b.count >= o + nc * 2 + 4 else { return nil }
        var codes: [String] = []
        for _ in 0..<nc {
            codes.append(String(decoding: b[o..<o + 2], as: UTF8.self))
            o += 2
        }
        let np = Int(LuskoNetPacked.be(b, o, 4))
        o += 4
        let pointsAt = o
        o += np * 5
        guard np > 0, b.count >= o + 8 else { return nil }
        let n4 = Int(LuskoNetPacked.be(b, o, 4)), n6 = Int(LuskoNetPacked.be(b, o + 4, 4))
        o += 8
        let end4 = o + n4 * 6, end6 = end4 + n6 * 10
        guard end6 <= b.count else { return nil }
        self.bytes = b
        self.codes = codes
        self.points = pointsAt
        self.pointCount = np
        self.v4 = o..<end4
        self.v6 = end4..<end6
    }

    /// The country and point of a PUBLIC address; "ZZ" and no point when the table does not know it.
    func lookup(_ ip: LuskoNetIP) -> (country: String, place: LuskoNetPlace?) {
        let range = ip.isV4 ? v4 : v6
        guard let at = LuskoNetPacked.row(bytes, in: range, stride: ip.isV4 ? 6 : 10, keyBytes: ip.isV4 ? 4 : 8,
                                          key: LuskoNetPacked.key(ip)) else { return ("ZZ", nil) }
        let point = Int(LuskoNetPacked.be(bytes, at + (ip.isV4 ? 4 : 8), 2))
        guard point > 0, point < pointCount else { return ("ZZ", nil) }
        let p = points + point * 5
        let code = Int(bytes[p])
        let lat = Int16(truncatingIfNeeded: LuskoNetPacked.be(bytes, p + 1, 2))
        let lon = Int16(truncatingIfNeeded: LuskoNetPacked.be(bytes, p + 3, 2))
        return (code < codes.count ? codes[code] : "ZZ", LuskoNetPlace(lat: Double(lat) / 2, lon: Double(lon) / 2))
    }

    func country(_ ip: LuskoNetIP) -> String { lookup(ip).country }
}

// MARK: - ASN table

/// DB-IP Lite "IP to ASN": the network (number and organisation) that announces an address.
final class LuskoNetASNTable {
    private let bytes: [UInt8]
    private let orgOffsets: [Int]    // offset of each org record: u32 asn, u8 length, name
    private let v4: Range<Int>
    private let v6: Range<Int>

    static let shared: LuskoNetASNTable? = LuskoNetResources.url("dbip-asn.bin")
        .flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
        .flatMap { LuskoNetASNTable(data: $0) }

    init?(data: Data) {
        guard let b = LuskoNetPacked.inflate(data, magic: "TGA1"), b.count >= 4 else { return nil }
        let no = Int(LuskoNetPacked.be(b, 0, 4))
        var o = 4
        var offsets: [Int] = []
        offsets.reserveCapacity(no)
        for _ in 0..<no {
            guard b.count >= o + 5 else { return nil }
            offsets.append(o)
            o += 5 + Int(b[o + 4])
        }
        guard no > 0, b.count >= o + 8 else { return nil }
        let n4 = Int(LuskoNetPacked.be(b, o, 4)), n6 = Int(LuskoNetPacked.be(b, o + 4, 4))
        o += 8
        let end4 = o + n4 * 8, end6 = end4 + n6 * 12
        guard end6 <= b.count else { return nil }
        self.bytes = b
        self.orgOffsets = offsets
        self.v4 = o..<end4
        self.v6 = end4..<end6
    }

    func lookup(_ ip: LuskoNetIP) -> (asn: Int, org: String)? {
        let range = ip.isV4 ? v4 : v6
        guard let at = LuskoNetPacked.row(bytes, in: range, stride: ip.isV4 ? 8 : 12, keyBytes: ip.isV4 ? 4 : 8,
                                          key: LuskoNetPacked.key(ip)) else { return nil }
        let org = Int(LuskoNetPacked.be(bytes, at + (ip.isV4 ? 4 : 8), 4))
        guard org > 0, org < orgOffsets.count else { return nil }
        let o = orgOffsets[org]
        let asn = Int(LuskoNetPacked.be(bytes, o, 4))
        let name = String(decoding: bytes[o + 5..<o + 5 + Int(bytes[o + 4])], as: UTF8.self)
        return (asn, name)
    }
}

// MARK: - Anycast

/// Networks whose addresses are anycast or front a CDN: the city table puts every address of one block in one city
/// (DB-IP files Cloudflare's 104.16.0.0/13 under Toronto), so the country it gives is wrong for the connection. Amazon
/// (16509) is left out: its edge ranges cannot be told from its regions by the number alone. Akamai, Google and
/// Microsoft are left out too: most of their addresses are unicast servers with a real location, so flagging the whole
/// network would hide places the table gets right.
enum LuskoNetAnycast {
    static let networks: [Int: String] = [
        13335: "Cloudflare", 54113: "Fastly",
    ]

    static func name(forASN asn: Int) -> String { networks[asn] ?? "" }
}

/// All three tables, for one address.
enum LuskoNetGeo {
    static func locate(_ ip: LuskoNetIP, city: LuskoNetCityTable? = .shared, asn: LuskoNetASNTable? = .shared) -> LuskoNetLocation {
        var loc = LuskoNetLocation()
        if let city {
            let r = city.lookup(ip)
            loc.country = r.country
            loc.place = r.place
        }
        if let n = asn?.lookup(ip) {
            loc.asn = n.asn
            loc.org = n.org
            loc.anycast = LuskoNetAnycast.name(forASN: n.asn)
        }
        return loc
    }
}

// MARK: - World map

final class LuskoNetWorld {
    /// The country outlines, each a closed ring of points on the 360 x 180 plane.
    let polygons: [[(x: Double, y: Double)]]
    /// ISO alpha-2 to the country's label point.
    let points: [String: (lon: Double, lat: Double)]

    static let shared: LuskoNetWorld = LuskoNetResources.url("world.json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { LuskoNetWorld(json: $0) } ?? LuskoNetWorld(polygons: [], points: [:])

    init(polygons: [[(x: Double, y: Double)]], points: [String: (lon: Double, lat: Double)]) {
        self.polygons = polygons
        self.points = points
    }

    init?(json: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let path = o["path"] as? String, let raw = o["points"] as? [String: [Double]] else { return nil }
        var pts: [String: (lon: Double, lat: Double)] = [:]
        for (k, v) in raw where v.count == 2 { pts[k] = (v[0], v[1]) }
        self.polygons = Self.parse(path: path)
        self.points = pts
    }

    /// An SVG path made only of M, L and Z (`M1 2L3 4L5 6Z`), as rings of points.
    static func parse(path: String) -> [[(x: Double, y: Double)]] {
        var rings: [[(x: Double, y: Double)]] = []
        var ring: [(x: Double, y: Double)] = []
        var number = ""
        var pending: [Double] = []
        func flushNumber() {
            if !number.isEmpty, let v = Double(number) { pending.append(v) }
            number = ""
            if pending.count == 2 { ring.append((pending[0], pending[1])); pending = [] }
        }
        for ch in path {
            switch ch {
            case "M", "L", "Z", "z":
                flushNumber()
                if ch == "M" || ch == "Z" || ch == "z" {
                    if !ring.isEmpty { rings.append(ring) }
                    ring = []
                }
            case " ", ",":
                flushNumber()
            default:
                number.append(ch)
            }
        }
        flushNumber()
        if !ring.isEmpty { rings.append(ring) }
        return rings
    }
}
