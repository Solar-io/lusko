// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer (System Monitor, Network tab, Connections). The parsers run on output captured from a real Mac
// (`Tests/Fixtures/NetworkAnalyzer/`: `netstat -anvl -f inet`, `-f inet6`, `nettop -L 1 -J bytes_in,bytes_out -x`,
// macOS 27.2; public addresses are the real remote servers, the tailnet address is replaced). Model and resolver
// cases are ported from Nolvi's model.test.ts and netstat_tests.rs. Expected values are written out by hand.
//
// `--test-suite=lusko-net-analyzer`

import Foundation

enum LuskoNetAnalyzerTests {
    static func run(_ suite: TestSuite) {
        suite.run("net: addresses") { addresses(suite) }
        suite.run("net: city and ASN tables") { geoTables(suite) }
        suite.run("net: anycast") { anycast(suite) }
        suite.run("net: history") { history(suite) }
        suite.run("net: netstat parsing") { netstat(suite) }
        suite.run("net: nettop parsing") { nettop(suite) }
        suite.run("net: rows") { rows(suite) }
        suite.run("net: summary and filters") { summaryAndFilters(suite) }
        suite.run("net: lists") { lists(suite) }
        suite.run("net: map") { map(suite) }
        suite.run("net: your mac") { yourMac(suite) }
        suite.run("net: resolver") { resolver(suite) }
        suite.run("net: poller") { poller(suite) }
        suite.run("net: live commands") { live(suite) }
    }

    // MARK: Helpers

    // Fixture socket numbers (not services): ephemeral client sockets, nc's listener, an ssh peer, mDNS.
    private static let eph: UInt16 = 3001, ncSocket: UInt16 = 8099, peerSocket: UInt16 = 4000, mdns: UInt16 = 5353

    private static func fixture(_ name: String) -> String {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Tests/Fixtures/NetworkAnalyzer/\(name)")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private static func ip(_ s: String) -> LuskoNetIP { LuskoNetIP(s)! }

    private static func endpoint(_ s: String?, _ p: UInt16) -> LuskoNetEndpoint { LuskoNetEndpoint(ip: s.map(ip), port: p) }

    private static func row(_ process: String = "curl", pid: Int = 10, proto: String = "tcp", local: String = "10.0.0.2",
                            lport: UInt16 = 3001, remote: String = "104.18.25.232", rport: UInt16 = 443,
                            state: String = "ESTABLISHED", dir: LuskoNetDirection = .outgoing, country: String = "CA",
                            name: String = "", place: LuskoNetPlace? = nil, anycast: String = "", live: Bool = true) -> LuskoNetRow {
        LuskoNetRow(process: process, pid: pid, proto: proto, local: local, lport: lport, remote: remote, rport: rport,
                    state: state, dir: dir, country: country, name: name, place: place, anycast: anycast, live: live)
    }

    private static let toronto = LuskoNetPlace(lat: 43.5, lon: -79.5)
    private static let ashburn = LuskoNetPlace(lat: 39.0, lon: -77.5)

    // MARK: Addresses

    private static func addresses(_ suite: TestSuite) {
        for a in ["127.0.0.1", "10.1.2.3", "172.16.0.9", "192.168.64.4", "169.254.1.1", "100.100.1.1", "224.0.0.251",
                  "0.0.0.0", "::1", "fe80::1", "fd1e:f183::2", "ff02::fb", "::ffff:192.168.1.5"] {
            suite.expect(ip(a).isLocal, "\(a) is local")
        }
        for a in ["8.8.8.8", "17.253.21.131", "100.63.0.1", "100.128.0.1", "172.32.0.1", "2001:4860:4860::8888",
                  "::ffff:8.8.8.8", "0.0.0.1"] {
            suite.expect(!ip(a).isLocal, "\(a) is public")
        }
        suite.expect(LuskoNetIP("garbage") == nil && LuskoNetIP("1.2.3") == nil, "not an address")
        suite.expect(ip("2606:1A40:0:0:0:0:0:22").description == "2606:1a40::22", "IPv6 prints in its short form")
        suite.expect(ip("192.168.64.4").description == "192.168.64.4", "IPv4 prints as written")

        let s = LuskoNetParse.splitAddr
        suite.expect(s("192.168.64.4.53803") == endpoint("192.168.64.4", 53803), "v4 and port")
        suite.expect(s("*.443") == endpoint(nil, 443), "wildcard host")
        suite.expect(s("*.*") == endpoint(nil, 0), "wildcard both")
        suite.expect(s("2606:1a40::22.853") == endpoint("2606:1a40::22", 853), "v6 and port")
        suite.expect(s("fe80::1%lo0.5353") == endpoint("fe80::1", mdns), "the zone is dropped")
        suite.expect(s("garbage") == nil && s("1.2.3.4.99999") == nil, "garbage has no endpoint")

        suite.expect(LuskoNetLogic.isLocalAddress("") && LuskoNetLogic.isLocalAddress("*"), "no address is this Mac's")
        suite.expect(LuskoNetLogic.isLocalAddress("fd7a:115c:a1e0::1:2") && LuskoNetLogic.isLocalAddress("100.64.0.7"),
                     "the tailnet is local")
        suite.expect(!LuskoNetLogic.isLocalAddress("8.8.8.8") && !LuskoNetLogic.isLocalAddress("nonsense"), "public is not local")
        suite.expect(LuskoNetLogic.isLocalAddress("8.8.8.8", own: ["8.8.8.8"]), "an address of this Mac is local")
        suite.expect(LuskoNetLogic.hostPort("1.2.3.4", 443) == "1.2.3.4:443"
                        && LuskoNetLogic.hostPort("2606:1a40::22", 853) == "[2606:1a40::22]:853"
                        && LuskoNetLogic.hostPort("", 1) == "", "host and port, IPv6 bracketed")
    }

    // MARK: City and ASN tables

    private static func geoTables(_ suite: TestSuite) {
        guard let city = LuskoNetCityTable.shared, let asn = LuskoNetASNTable.shared else {
            suite.expect(false, "the bundled city and ASN tables load")
            return
        }
        // Expected values read off the DB-IP CSVs themselves (a linear scan of start and end), then rounded to half a
        // degree by hand: Ashburn 39.0438,-77.4874 is (39.0, -77.5); Anthony KS 37.1534,-98.0312 is (37.0, -98.0).
        let cases: [(String, String, Double, Double)] = [
            ("17.253.21.131", "US", 39.0, -77.5), ("192.0.43.8", "US", 37.0, -98.0), ("1.1.1.1", "AU", -34.0, 151.0),
            ("193.0.14.129", "NL", 52.5, 5.0), ("202.12.27.33", "JP", 35.5, 139.5),
            ("2a00:1450:4001:81b::200e", "DE", 50.0, 8.5), ("150.171.110.211", "US", 39.0, -77.0),
        ]
        for (a, country, lat, lon) in cases {
            let r = city.lookup(ip(a))
            suite.expect(r.country == country && r.place == LuskoNetPlace(lat: lat, lon: lon),
                         "\(a) is \(country) at \(lat),\(lon), got \(r.country) \(String(describing: r.place))")
        }
        suite.expect(city.lookup(ip("0.0.0.1")).country == "ZZ" && city.lookup(ip("0.0.0.1")).place == nil, "unallocated space has no place")

        let n = asn.lookup(ip("104.18.20.219"))
        suite.expect(n?.asn == 13335 && n?.org == "Cloudflare, Inc.", "104.18.20.219 is Cloudflare, got \(String(describing: n))")
        suite.expect(asn.lookup(ip("17.253.21.131"))?.asn == 6185 && asn.lookup(ip("17.253.21.131"))?.org == "Apple Inc.", "Apple")
        suite.expect(asn.lookup(ip("151.101.1.140"))?.asn == 54113, "Fastly")
        suite.expect(asn.lookup(ip("2606:4700::1111"))?.asn == 13335, "Cloudflare over IPv6")
        suite.expect(asn.lookup(ip("2a00:1450:4001:81b::200e"))?.asn == 15169, "Google over IPv6")
        suite.expect(asn.lookup(ip("192.0.43.8"))?.org == "ICANN", "ICANN")

        let cityData = try! Data(contentsOf: LuskoNetResources.url("dbip-city.bin")!)
        let asnData = try! Data(contentsOf: LuskoNetResources.url("dbip-asn.bin")!)
        suite.expect(LuskoNetCityTable(data: Data()) == nil && LuskoNetASNTable(data: Data()) == nil, "an empty table is refused")
        suite.expect(LuskoNetCityTable(data: Data("NOPE".utf8) + Data(count: 20)) == nil, "a wrong magic is refused")
        suite.expect(LuskoNetCityTable(data: cityData.prefix(cityData.count / 2)) == nil, "a truncated city table is refused")
        suite.expect(LuskoNetASNTable(data: asnData.prefix(asnData.count / 2)) == nil, "a truncated ASN table is refused")
        suite.expect(LuskoNetCityTable(data: asnData) == nil, "the ASN table is not a city table")
    }

    // MARK: Anycast

    private static func anycast(_ suite: TestSuite) {
        // DB-IP Lite files Cloudflare's 104.16.0.0/13 under Toronto, so the city table alone says "Canada".
        let cf = LuskoNetGeo.locate(ip("104.18.20.219"))
        suite.expect(cf.country == "CA" && cf.place == toronto, "the city table does say Toronto for 104.18.20.219, got \(cf)")
        suite.expect(cf.anycast == "Cloudflare" && cf.asn == 13335, "and the ASN table flags it as Cloudflare anycast")
        let fastly = LuskoNetGeo.locate(ip("151.101.1.140"))
        suite.expect(fastly.anycast == "Fastly" && fastly.country == "CA", "Fastly's 151.101.0.0/16 is flagged too")
        suite.expect(LuskoNetGeo.locate(ip("2606:4700::1111")).anycast == "Cloudflare", "and so is Cloudflare over IPv6")
        suite.expect(LuskoNetGeo.locate(ip("23.14.141.10")).anycast.isEmpty, "Akamai edge servers are unicast: placed, not flagged")
        suite.expect(LuskoNetGeo.locate(ip("142.250.190.78")).anycast.isEmpty, "Google's servers are placed, not flagged")
        let apple = LuskoNetGeo.locate(ip("17.253.21.131"))
        suite.expect(apple.anycast.isEmpty && apple.place == ashburn && apple.org == "Apple Inc.", "a unicast address keeps its city point")
        suite.expect(LuskoNetAnycast.networks == [13335: "Cloudflare", 54113: "Fastly"],
                     "only whole-network anycast CDNs are flagged")

        // A flagged row is never plotted and never shows a country that the data only guessed.
        let socks = [LuskoNetSock(process: "a", pid: 1, proto: "tcp", local: ip("10.0.0.2"), lport: eph, remote: ip("104.18.20.219"), rport: 443, state: "ESTABLISHED"),
                     LuskoNetSock(process: "a", pid: 1, proto: "udp", local: ip("10.0.0.2"), lport: eph + 1, remote: ip("17.253.21.131"), rport: 443, state: ""),
                     LuskoNetSock(process: "a", pid: 1, proto: "tcp", local: ip("10.0.0.2"), lport: eph + 2, remote: ip("192.0.43.8"), rport: 443, state: "ESTABLISHED")]
        let rows = LuskoNetRows.rows(socks, locate: { LuskoNetGeo.locate($0) }, nameOf: { _ in nil })
        suite.expect(LuskoNetLogic.countryLabel(rows[0]) == "Cloudflare (anycast)" && !LuskoNetLogic.isMapped(rows[0]), "Cloudflare reads as anycast, not Canada")
        suite.expect(LuskoNetLogic.countryLabel(rows[1]) == "United States" && LuskoNetLogic.isMapped(rows[1]), "a QUIC (UDP) socket with a peer is listed and placed")
        suite.expect(rows[1].proto == "udp" && rows[1].dir == .outgoing, "UDP with a remote end is outgoing")
        suite.expect(rows[2].place == LuskoNetPlace(lat: 37.0, lon: -98.0) && rows[2].org == "ICANN" && rows[2].asn == 16876, "ICANN: a city point, a network")
        let markers = LuskoNetLogic.mapMarkers(rows)
        suite.expect(markers.map(\.place) == [LuskoNetPlace(lat: 37.0, lon: -98.0), ashburn], "two city markers, none for Cloudflare, got \(markers.map(\.place))")
        let sum = LuskoNetLogic.summarize(rows)
        suite.expect(sum.anycast == 1 && sum.unmapped == 1 && sum.countries == 1 && sum.hubs == 3, "anycast counts as unmapped: \(sum)")

        // The real capture of this Mac (a test Mac, macOS 27.2): every public peer is placed or flagged, none is guessed.
        let real = LuskoNetRows.rows(LuskoNetParse.netstat(fixture("ns4.txt")), locate: { LuskoNetGeo.locate($0) }, nameOf: { _ in nil })
        let ms = real.first { $0.process == "Code Helper" }
        suite.expect(ms?.anycast == "" && ms?.org == "Microsoft Corporation" && ms.map(LuskoNetLogic.isMapped) == true,
                     "the captured Microsoft connection is placed on the map with its network named")
        let anthropic = real.first { $0.remote == "160.79.104.10" }
        suite.expect(anthropic != nil && anthropic?.asn != 0 && !(anthropic?.org.isEmpty ?? true), "the captured peer has a network, got \(String(describing: anthropic))")
    }

    // MARK: History

    private static func history(_ suite: TestSuite) {
        let open = row("Safari", pid: 200, lport: eph, remote: "17.253.21.131", country: "US", place: ashburn)
        let h = LuskoNetHistory()
        h.observe([open, row("nc", pid: 31, local: "*", lport: ncSocket, remote: "", rport: 0, dir: .listening, country: ""),
                   row("sshd", pid: 7, remote: "192.168.1.5", dir: .incoming, country: "")], at: 1000, window: 3600)
        suite.expect(h.count == 1, "one destination is kept: a listener and a LAN peer are not destinations, got \(h.count)")

        // The socket has closed: it is not in the live rows any more, and the destination is still there.
        let later = h.display(live: [], at: 1030, window: 3600)
        suite.expect(later.count == 1 && later[0].remote == "17.253.21.131" && later[0].live == false && later[0].state == "Closed",
                     "the destination survives its socket, marked closed")
        suite.expect(LuskoNetLogic.mapMarkers(later).map(\.place) == [ashburn] && LuskoNetLogic.mapMarkers(later)[0].live == false,
                     "and it stays on the map, as a closed (dim) marker")

        // The same destination open again from another socket: one row, and it is live.
        let again = row("Safari", pid: 200, lport: eph + 7, remote: "17.253.21.131", country: "US", place: ashburn)
        let both = h.display(live: [again], at: 1031, window: 3600)
        suite.expect(both.count == 1 && both[0].live && both[0].lport == eph + 7, "a reopened destination is not listed twice")
        suite.expect(LuskoNetLogic.mapMarkers(both)[0].live, "its marker is live")

        // Retention and expiry.
        let w = LuskoNetHistory()
        w.observe([open], at: 1000, window: 300)
        suite.expect(w.display(live: [], at: 1299, window: 300).count == 1, "inside the window it is still there")
        suite.expect(w.display(live: [], at: 1301, window: 300).isEmpty, "past the window it is gone from the display")
        w.observe([], at: 1301, window: 300)
        suite.expect(w.count == 0, "and dropped from memory on the next poll")
        let wide = LuskoNetHistory()
        wide.observe([open], at: 1000, window: LuskoNetWindow.day.rawValue)
        suite.expect(wide.display(live: [], at: 1000 + 86_399, window: LuskoNetWindow.day.rawValue).count == 1
                        && wide.display(live: [], at: 1000 + 86_401, window: LuskoNetWindow.day.rawValue).isEmpty, "24 hours")
        suite.expect(LuskoNetWindow.allCases.map(\.rawValue) == [300, 3600, 86_400], "the window is 5 minutes, an hour or 24 hours")
        let refreshed = LuskoNetHistory()
        refreshed.observe([open], at: 1000, window: 300)
        refreshed.observe([open], at: 1250, window: 300)
        suite.expect(refreshed.display(live: [], at: 1500, window: 300).count == 1, "a destination seen again lives on from the last sighting")

        let cap = LuskoNetHistory(cap: 3)
        for i in 1...5 { cap.observe([row(remote: "9.9.9.\(i)", country: "US", place: ashburn)], at: Double(1000 + i), window: 3600) }
        suite.expect(cap.count == 3, "the history is capped, dropping the oldest")
    }

        // MARK: netstat

    private static func netstat(_ suite: TestSuite) {
        let v4 = LuskoNetParse.netstat(fixture("ns4.txt"))
        suite.expect(v4.count == 10, "ten readable IPv4 rows, got \(v4.count)")
        let code = v4.first { $0.process == "Code Helper" }
        suite.expect(code?.pid == 685 && code?.state == "ESTABLISHED" && code?.remote == ip("150.171.110.211")
                        && code?.rport == 443 && code?.local == ip("10.0.1.236") && code?.lport == 49706,
                     "a name with a space and a public peer")
        let listen = v4.first { $0.process == "backrest" }
        suite.expect(listen?.state == "LISTEN" && listen?.lport == 9898 && listen?.remote == nil && listen?.rport == 0,
                     "a listener has no peer")
        suite.expect(v4.contains { $0.process == "Brave Browser He" && $0.pid == 89486 }, "a 16-character name is kept whole")
        suite.expect(v4.contains { $0.process == "2.1.328" && $0.pid == 61635 }, "a dotted process name keeps its dots")
        suite.expect(v4.allSatisfy { $0.pid > 0 && !$0.process.isEmpty }, "every row names a live process")
        suite.expect(!v4.contains { $0.remote == ip("3.221.103.89") }, "the FIN_WAIT_1 row has no process (`:17519`) and is dropped")
        suite.expect(!v4.contains { $0.state == "TIME_WAIT" }, "the orphaned TIME_WAIT row (`:1678`) is dropped")
        let udp = v4.filter { $0.proto == "udp" }
        suite.expect(udp.count == 3 && udp.allSatisfy { $0.state.isEmpty }, "UDP rows have no state column")
        suite.expect(udp.first { $0.remote == ip("127.0.0.1") }?.rport == 53949, "a connected UDP socket has a peer")
        suite.expect(udp.contains { $0.remote == nil && $0.lport == mdns }, "a bound UDP socket has none")

        let v6 = LuskoNetParse.netstat(fixture("ns6.txt"))
        suite.expect(v6.count == 5, "five IPv6 rows, got \(v6.count)")
        let ssh = v6.first { $0.process == "sshd-session" }
        suite.expect(ssh?.local == ip("fd68:480a:5eb8:4ee7:1024:6e9c:4d63:dec7") && ssh?.lport == 22
                        && ssh?.remote == ip("fd68:480a:5eb8:4ee7:32:58a0:5736:f526") && ssh?.rport == 65403,
                     "full-length IPv6 addresses parse")
        suite.expect(v6.first { $0.process == "rapportd" && $0.proto == "tcp" }?.remote == ip("fe80::1c72:d1a4:8514:b948"),
                     "a link-local address loses its %en0 zone")
        suite.expect(v6.contains { $0.process == "io.tailscale.ipn" && $0.state == "LISTEN" && $0.lport == 5362 },
                     "a listener on a tailnet address")
        suite.expect(v6.contains { $0.proto == "udp" && $0.lport == 41641 && $0.remote == nil }, "UDP over IPv6")

        // Without `-l`, macOS cuts a long IPv6 address (`fd68:480a:5eb8:4.22`), which is not an address: the row is
        // skipped rather than guessed at. This is why the command passes `-l`.
        let header = fixture("ns6.txt").split(separator: "\n").prefix(2).joined(separator: "\n")
        let cut = "tcp6       0      0  fd68:480a:5eb8:4.22    fd68:480a:5eb8:4.65403 ESTABLISHED       153636        75186  131072  131376     sshd-session:17278  00182 0000000c 000000000283b4b1 00000080 01000800      2      0 000000"
        suite.expect(LuskoNetParse.netstat("\(header)\n\(cut)\n").isEmpty, "a cut IPv6 address is skipped")
        suite.expect(LuskoNetCommand.netstatArgs("inet6") == ["-anvl", "-f", "inet6"], "netstat is asked for whole IPv6 addresses")

        let wide = "tcp6       0      0  fd1e:f183:bbe4:4a2:1c3e:99ff:fe10:2b7.58173   2606:1a40::22.853        ESTABLISHED         840         1200  131072  131072    Google Chrome H:1234    00000 00000000 0000000000000000 00000000 00000000      0      0 000000"
        let w = LuskoNetParse.netstat("\(header)\n\(wide)\n")
        suite.expect(w.count == 1 && w[0].process == "Google Chrome H" && w[0].pid == 1234 && w[0].rport == 853
                        && w[0].remote == ip("2606:1a40::22"), "a public IPv6 peer and a name with spaces")

        let extra = "tcp4       0      0  10.0.0.1.1000  8.8.8.8.53  ESTABLISHED 0 0 1 1 ghost:99 00000 00000000 0000000000000000 00000000 00000000 0 0 000000"
        suite.expect(!LuskoNetParse.netstat("\(fixture("ns4.txt"))\n\(extra)\n").contains { $0.process == "ghost" },
                     "the multipath table is not read twice")
        suite.expect(LuskoNetParse.netstat("").isEmpty, "empty in, nothing out")
        suite.expect(LuskoNetParse.netstat("tcp4 1 2 3\nProto\ntcp4 a b c d e f g h i j k").isEmpty, "garbage in, nothing out")
    }

    private static func nettop(_ suite: TestSuite) {
        let t = LuskoNetParse.nettop(fixture("nt.txt"))
        let aps = t.filter { $0.process == "apsd" }
        // The capture lists apsd (pid 146) twice; the totals add up: 2 x 12686575 in, 2 x 8914910 out.
        suite.expect(aps.count == 1 && aps[0].pid == 146 && aps[0].bytesIn == 25_373_150 && aps[0].bytesOut == 17_829_820,
                     "a process listed twice is summed once")
        let mdnsResponder = t.first { $0.process == "mDNSResponder" }
        suite.expect(mdnsResponder?.pid == 198 && mdnsResponder?.bytesIn == 1_340_826_568 && mdnsResponder?.bytesOut == 92_654_940,
                     "per-process totals")
        suite.expect(t.first { $0.process == "launchd" }?.pid == 1, "launchd is pid 1")
        suite.expect(t.allSatisfy { !$0.process.contains("<->") && !$0.process.hasPrefix("tcp") && !$0.process.hasPrefix("udp") },
                     "per-connection rows are skipped")
        suite.expect(LuskoNetParse.nettop("").isEmpty && LuskoNetParse.nettop("x,y\n,,,\n.5,1,2,").isEmpty, "garbage gives nothing")
        let twice = LuskoNetParse.nettop("curl.9,10,20,\ncurl.9,1,2,\n")
        suite.expect(twice.count == 1 && twice[0].bytesIn == 11 && twice[0].bytesOut == 22, "sums add")
        suite.expect(LuskoNetCommand.nettopTimeout > LuskoNetCommand.nettopMeasuredMaxSeconds * 2
                        && LuskoNetCommand.nettopTimeout > 5.19, "the nettop limit is above its measured sample time")
        suite.expect(LuskoNetCommand.nettopArgs == ["-L", "1", "-J", "bytes_in,bytes_out", "-x"], "nettop's arguments")
    }

    // MARK: Rows

    private static func rows(_ suite: TestSuite) {
        let socks = LuskoNetParse.netstat(fixture("ns4.txt")) + LuskoNetParse.netstat(fixture("ns6.txt"))
        let listen = Set(socks.filter { $0.proto == "tcp" && $0.state == "LISTEN" }.map(\.lport))
        suite.expect(LuskoNetRows.direction(socks.first { $0.process == "backrest" }!, listenPorts: listen) == .listening,
                     "LISTEN is listening")
        suite.expect(LuskoNetRows.direction(socks.first { $0.process == "sshd-session" }!, listenPorts: listen) == .outgoing,
                     "no listener on port 22 in this capture, so this one is outgoing")
        let udpBound = socks.first { $0.proto == "udp" && $0.lport == 41641 }!
        suite.expect(LuskoNetRows.direction(udpBound, listenPorts: listen) == .listening, "a bound UDP socket is listening")
        let udpPeer = LuskoNetSock(process: "x", pid: 1, proto: "udp", local: nil, lport: eph, remote: ip("8.8.8.8"), rport: 53, state: "")
        suite.expect(LuskoNetRows.direction(udpPeer, listenPorts: listen) == .outgoing, "a UDP socket with a peer is outgoing")
        let incoming = LuskoNetSock(process: "sshd", pid: 7, proto: "tcp", local: ip("10.0.0.2"), lport: 22,
                                    remote: ip("192.168.1.5"), rport: peerSocket, state: "ESTABLISHED")
        suite.expect(LuskoNetRows.direction(incoming, listenPorts: [22]) == .incoming, "a local port that listens is incoming")

        var asked: [LuskoNetIP] = []
        let r = LuskoNetRows.rows(socks, locate: { LuskoNetGeo.locate($0) }, nameOf: {
            asked.append($0)
            return $0 == ip("150.171.110.211") ? "ms.test" : nil
        })
        let code = r.first { $0.process == "Code Helper" }
        suite.expect(code?.dir == .outgoing && code?.remote == "150.171.110.211" && code?.rport == 443,
                     "an outgoing row names its remote end")
        suite.expect(code?.name == "ms.test", "the cached name lands on the row")
        suite.expect(code?.country == "US" && code?.anycast == "", "the country comes from the table, got \(code?.country ?? "nil")")
        let back = r.first { $0.process == "backrest" }
        suite.expect(back?.dir == .listening && back?.remote == "" && back?.country == "" && back?.rport == 0,
                     "a listener has no remote, country or port")
        let brave = r.first { $0.process == "Brave Browser" }
        suite.expect(brave?.country == "" && brave?.name == "", "loopback has no country and is never looked up")
        suite.expect(!asked.contains { $0.isUnspecified } && !asked.contains { $0.isLoopback }, "wildcards and loopback are never looked up")
        let ula = r.first { $0.process == "sshd-session" }
        suite.expect(ula?.country == "" && ula?.remote == "fd68:480a:5eb8:4ee7:32:58a0:5736:f526", "a unique-local peer is local")
        suite.expect(code?.key == "685|tcp|10.0.1.236|49706|150.171.110.211|443", "a row's key")
    }

    // MARK: Summary and filters

    private static let sample: [LuskoNetRow] = [
        row(place: toronto),
        row("Safari", pid: 200, lport: eph + 1, remote: "17.253.21.131", country: "US", name: "apple.test", place: ashburn),
        row("Safari", pid: 200, lport: eph + 2, remote: "17.253.21.131", country: "US", name: "apple.test", place: ashburn),
        row("nc", pid: 31, local: "*", lport: ncSocket, remote: "", rport: 0, state: "LISTEN", dir: .listening, country: ""),
        row("sshd", pid: 7, lport: 22, remote: "192.168.1.5", rport: peerSocket, dir: .incoming, country: ""),
        row("weird", pid: 99, lport: eph + 3, remote: "203.0.113.9", country: "ZZ"),
        row("tiny", pid: 98, lport: eph + 4, remote: "5.5.5.5", country: "QQ"),
    ]

    private static func summaryAndFilters(_ suite: TestSuite) {
        // 7 connections (listening included), 5 outbound, 1 listening, 4 hubs (104.18.25.232, 17.253.21.131,
        // 203.0.113.9, 5.5.5.5), 2 mapped countries (CA, US), 2 unmapped (ZZ, QQ), 6 processes.
        suite.expect(LuskoNetLogic.summarize(sample) == LuskoNetSummary(connections: 7, outbound: 5, listening: 1, hubs: 4,
                                                                         countries: 2, unmapped: 2, processes: 6),
                     "the count line")
        let five = (0..<5).map { row("p\($0)", pid: [420, 420, 420, 483, 931][$0], local: "*", lport: UInt16($0 + 1), remote: "",
                                     rport: 0, state: "LISTEN", dir: .listening, country: "") }
        suite.expect(LuskoNetLogic.summarize(five) == LuskoNetSummary(connections: 5, outbound: 0, listening: 5, hubs: 0,
                                                                       countries: 0, unmapped: 0, processes: 3),
                     "five listening sockets are five connections, none outbound")
        suite.expect(LuskoNetLogic.summarize([]) == LuskoNetSummary(), "an empty table is all zeros")
        let tiles = LuskoNetLogic.overviewTiles(LuskoNetLogic.summarize(sample))
        suite.expect(tiles.map(\.id) == ["outbound", "listening", "countries", "hubs"] && tiles.map(\.n) == [5, 1, 2, 4],
                     "the tiles, in order")
        suite.expect(LuskoNetLogic.countLabel(1, "hub", "hubs") == "1 hub" && LuskoNetLogic.countLabel(0, "hub", "hubs") == "0 hubs"
                        && LuskoNetLogic.countLabel(3, "country", "countries") == "3 countries", "count grammar")

        func pids(_ f: LuskoNetFilter) -> [Int] { LuskoNetLogic.filterRows(sample, f).map(\.pid) }
        suite.expect(pids(LuskoNetFilter(text: "SAF")) == [200, 200], "by name, any case")
        suite.expect(LuskoNetLogic.filterRows(sample, LuskoNetFilter(text: "31")).map(\.process) == ["nc"], "by PID")
        suite.expect(pids(LuskoNetFilter(text: "  ")).count == 7, "blank shows all")
        suite.expect(pids(LuskoNetFilter(text: "nomatch")).isEmpty, "no match")
        suite.expect(pids(LuskoNetFilter(text: "9")).sorted() == [98, 99], "digits are a PID prefix as well as a name substring")
        suite.expect(LuskoNetLogic.filterRows(sample, LuskoNetFilter(unmappedOnly: true)).map(\.process).sorted() == ["tiny", "weird"],
                     "unmapped keeps outside connections the map cannot place")
        suite.expect(pids(LuskoNetFilter(process: 200)).count == 2, "one process")
        suite.expect(LuskoNetLogic.filterRows(sample, LuskoNetFilter(scope: .local)).map(\.process).sorted() == ["nc", "sshd"],
                     "local scope: listening and LAN rows")
        suite.expect(LuskoNetLogic.filterRows(sample, LuskoNetFilter(scope: .external)).count == 5, "external scope: the rest")

        suite.expect(LuskoNetLogic.countryName("DE") == "Germany", "DE is Germany")
        suite.expect(LuskoNetLogic.countryName("") == "Local network" && LuskoNetLogic.countryName("ZZ") == "Unknown",
                     "local and unknown have words of their own")
    }

    private static func lists(_ suite: TestSuite) {
        let l = LuskoNetLogic.processList(sample)
        suite.expect(l.first == LuskoNetProcessEntry(pid: 200, process: "Safari", connections: 2, listening: 0), "busiest first")
        suite.expect(l.first { $0.process == "nc" } == LuskoNetProcessEntry(pid: 31, process: "nc", connections: 0, listening: 1), "a listener")
        suite.expect(l.count == 6, "one entry per process")

        suite.expect(LuskoNetLogic.sortRows(sample).map(\.process) == ["curl", "nc", "Safari", "Safari", "sshd", "tiny", "weird"],
                     "sorted by process")
        suite.expect(LuskoNetLogic.sortRows(sample, descending: true).first?.process == "weird", "descending")
        let byPort = LuskoNetLogic.sortRows(sample, by: .port).map(\.process)
        suite.expect(byPort.first == "curl" && byPort.last == "nc", "443 ties break on the name; a listener sorts by its local port")

        let d = LuskoNetDestinations()
        d.seen([row(remote: "1.1.1.1", country: "AU")], at: 100)
        d.seen([row(remote: "2.2.2.2", country: "US"), row(remote: "", dir: .listening), row(remote: "192.168.1.1", country: "")], at: 200)
        d.seen([row(remote: "1.1.1.1", country: "AU")], at: 300)
        suite.expect(d.list(5).map(\.remote) == ["2.2.2.2", "1.1.1.1"] && d.list(1).count == 1 && d.count == 2,
                     "newest first; a repeat does not move an old destination; listening and local rows are not destinations")
        let capped = LuskoNetDestinations(cap: 3)
        for i in 1...5 { capped.seen([row(remote: "9.9.9.\(i)")], at: TimeInterval(i)) }
        suite.expect(capped.count == 3 && capped.list(9).map(\.remote) == ["9.9.9.5", "9.9.9.4", "9.9.9.3"], "capped, dropping the least recent")
        let named = LuskoNetDestinations()
        named.seen([row(remote: "4.4.4.4")], at: 1)
        named.seen([row(remote: "4.4.4.4", name: "four.test")], at: 2)
        named.seen([row(remote: "4.4.4.4", name: "")], at: 3)
        suite.expect(named.list(1).first?.name == "four.test", "a name learned later is kept")

        let t = LuskoNetLogic.topTalkers([
            LuskoNetTraffic(process: "a", pid: 1, bytesIn: 10, bytesOut: 5), LuskoNetTraffic(process: "b", pid: 2, bytesIn: 1000, bytesOut: 1),
            LuskoNetTraffic(process: "idle", pid: 3, bytesIn: 0, bytesOut: 0), LuskoNetTraffic(process: "c", pid: 4, bytesIn: 0, bytesOut: 200),
        ], limit: 2)
        suite.expect(t.map(\.process) == ["b", "c"] && t.map(\.total) == [1001, 200], "ranked by bytes moved; idle left out")
        let got = [0, 999, 1000, 1536, 99_999, 100_000, 2_500_000, 7_340_000_000].map { LuskoNetLogic.formatBytes($0) }
        suite.expect(got == ["Zero bytes", "999 bytes", "1 KB", "2 KB", "100 KB", "100 KB", "2.5 MB", "7.34 GB"], "byte format: \(got)")
    }

    // MARK: Map

    private static func map(_ suite: TestSuite) {
        let w = LuskoNetWorld.shared
        suite.expect(w.polygons.count > 100 && w.polygons.allSatisfy { $0.count >= 3 }, "the outline has rings, got \(w.polygons.count)")
        suite.expect(w.polygons.allSatisfy { $0.allSatisfy { $0.x >= 0 && $0.x <= 360 && $0.y >= 0 && $0.y <= 180 } }, "every point is on the plane")
        suite.expect(w.points.count > 200, "label points for the countries, got \(w.points.count)")
        suite.expect(w.points["US"]?.lon == -97.5 && w.points["US"]?.lat == 39.5, "Natural Earth's label point for the US")
        suite.expect((w.points["FR"]?.lon ?? -1) > 0 && (w.points["NO"]?.lon ?? -1) > 0, "France and Norway have points")
        let tiny = LuskoNetWorld.parse(path: "M0.5 1.5L2 3L4 5ZM10 10L11 10L11 11Z")
        suite.expect(tiny.count == 2 && tiny[0].count == 3 && tiny[0][2].x == 4 && tiny[1][0].y == 10, "the path parser")

        let p = LuskoNetLogic.project(lon: -97.5, lat: 39.5)
        suite.expect(p.x == 82.5 && p.y == 50.5, "equirectangular projection")
        let origin = LuskoNetLogic.project(lon: 0, lat: 0), corner = LuskoNetLogic.project(lon: -180, lat: 90)
        suite.expect(origin.x == 180 && origin.y == 90 && corner.x == 0 && corner.y == 0, "its centre and corner")
        let m = LuskoNetLogic.mapMarkers(sample)
        suite.expect(m.map(\.country) == ["CA", "US"] && m.map(\.count) == [1, 2] && m.map(\.place) == [toronto, ashburn], "one marker per place")
        suite.expect(m[1].x == 102.5 && m[1].y == 51.0, "the Ashburn marker")
        let sameCountry = [row(remote: "1.1.1.1", country: "US", place: ashburn), row(remote: "2.2.2.2", country: "US", place: LuskoNetPlace(lat: 34.0, lon: -118.0))]
        suite.expect(LuskoNetLogic.mapMarkers(sameCountry).count == 2, "two cities in one country are two markers, not one in Kansas")
        suite.expect(LuskoNetLogic.isMapped(row(country: "US", place: ashburn)) && !LuskoNetLogic.isMapped(row(country: "US"))
                        && !LuskoNetLogic.isMapped(row(country: "ZZ", place: ashburn)) && !LuskoNetLogic.isMapped(row(country: "", place: ashburn))
                        && !LuskoNetLogic.isMapped(row(country: "CA", place: toronto, anycast: "Cloudflare")), "what is mapped")

        let reset = LuskoNetViewRect.reset
        suite.expect(reset.zoomed(by: 2) == LuskoNetViewRect(x: 90, y: 42, w: 180, h: 72), "zooming in halves the view about the centre")
        suite.expect(reset.zoomed(by: 2, fx: 0, fy: 0) == LuskoNetViewRect(x: 0, y: 6, w: 180, h: 72), "about a corner")
        suite.expect(reset.zoomed(by: 0.1) == reset, "no zooming out past the whole map")
        suite.expect(reset.zoomed(by: 100).w == 45, "8x at most")
        let z = reset.zoomed(by: 4)
        suite.expect(z.panned(dx: -9, dy: -9).x == 0 && z.panned(dx: -9, dy: -9).y == 6, "panning stops at the top left")
        suite.expect(z.panned(dx: 9, dy: 9).x == 270 && z.panned(dx: 9, dy: 9).y == 114, "and the bottom right")
    }

    // MARK: Resolver (the privacy contract: at most 4 at once, 10 minutes, only when asked)

    private static func waitFor(_ f: () -> Bool) -> Bool {
        for _ in 0..<200 {
            if f() { return true }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return false
    }

    private final class Counter {
        private let lock = NSLock()
        private var current = 0, peakValue = 0, totalValue = 0
        func enter() { lock.withLock { current += 1; peakValue = max(peakValue, current) } }
        func leave() { lock.withLock { current -= 1; totalValue += 1 } }
        var peak: Int { lock.withLock { peakValue } }
        var total: Int { lock.withLock { totalValue } }
        func bump() { lock.withLock { totalValue += 1 } }
    }

    // MARK: Your Mac

    private static func yourMac(_ suite: TestSuite) {
        typealias L = LuskoNetHomeLogic
        // The pin: lon + 180, 90 - lat, clamped to the globe.
        let p = L.pin(LuskoNetHome(lat: 40, lon: -100))
        suite.expect(p.x == 80 && p.y == 50, "the pin is on the plane at (80, 50), got \(p)")
        let far = L.pin(LuskoNetHome(lat: 123, lon: -500))
        suite.expect(far.x == 0 && far.y == 0, "an impossible position is clamped to the corner, got \(far)")

        // A long hop bows up by 40 (the cap); the middle of the curve is a quarter of the way up from the chord.
        let long = L.arc(from: (80, 50), to: (280, 50))
        suite.expect(long.cx == 180 && long.cy == 10, "control point of a 200-unit hop, got (\(long.cx), \(long.cy))")
        let mid = long.point(0.5)
        suite.expect(mid.x == 180 && mid.y == 30, "the curve's middle, got \(mid)")
        suite.expect(long.point(0).x == 80 && long.point(0).y == 50 && long.point(1).x == 280 && long.point(1).y == 50, "it starts at the pin and ends at the marker")
        // A short hop lifts by a quarter of its length.
        let short = L.arc(from: (100, 50), to: (104, 50))
        suite.expect(short.cx == 102 && short.cy == 49, "control point of a 4-unit hop, got (\(short.cx), \(short.cy))")

        // One arc per marker, none for the city the pin is in.
        let markers = LuskoNetLogic.mapMarkers(sample)
        let all = L.arcs(from: LuskoNetHome(lat: 40, lon: -100), to: markers)
        suite.expect(all.count == 2 && all[0].marker.place == toronto && all[1].marker.place == ashburn, "an arc to Toronto and to Ashburn")
        suite.expect(all[1].arc.x0 == 80 && all[1].arc.y0 == 50 && all[1].arc.x1 == 102.5 && all[1].arc.y1 == 51, "the Ashburn arc runs pin to marker")
        let inToronto = L.arcs(from: LuskoNetHome(lat: 43.5, lon: -79.5), to: markers)
        suite.expect(inToronto.count == 1 && inToronto[0].marker.place == ashburn, "no arc to your own city")
        suite.expect(L.arcs(from: LuskoNetHome(lat: 40, lon: -100), to: []).isEmpty, "no markers, no arcs")

        // The Origin label.
        let paris = LuskoNetHome(lat: 48.86, lon: 2.35)
        suite.expect(L.coordinates(paris) == "48.9 N, 2.4 E", "coordinates, got \(L.coordinates(paris))")
        suite.expect(L.coordinates(LuskoNetHome(lat: -33.9, lon: -70.7)) == "33.9 S, 70.7 W", "southern and western hemispheres")
        suite.expect(L.originLabel(place: "Paris, France", home: paris) == "Paris, France", "the city when there is one")
        suite.expect(L.originLabel(place: nil, home: paris) == "48.9 N, 2.4 E" && L.originLabel(place: "  ", home: paris) == "48.9 N, 2.4 E", "else the coordinates")
        suite.expect(L.placeName(city: "Paris", country: "France") == "Paris, France" && L.placeName(city: "Paris", country: nil) == "Paris"
                        && L.placeName(city: "", country: "France") == "France" && L.placeName(city: nil, country: nil) == nil, "city and country names")

        // What macOS said, and the words for it.
        suite.expect(L.state(servicesEnabled: false, auth: .allowed) == .off && L.state(servicesEnabled: false, auth: .denied) == .off, "services off wins")
        suite.expect(L.state(servicesEnabled: true, auth: .denied) == .denied, "denied")
        suite.expect(L.state(servicesEnabled: true, auth: .allowed) == .locating && L.state(servicesEnabled: true, auth: .notDetermined) == .locating, "allowed and undecided both go on to locate")
        suite.expect(L.note(.denied) == "Location Services is required to draw your Mac. Allow Lusko in System Settings › Privacy & Security › Location Services.", "denied note")
        suite.expect(L.note(.off) == "Location Services is off. To draw your Mac, turn it on in System Settings › Privacy & Security › Location Services, then allow Lusko.", "off note")
        suite.expect(L.note(.unavailable) == "Your Mac's location is not available, so lines are not drawn.", "unavailable note")
        suite.expect(L.note(.declined) == "Your Mac is not shown on the map.", "declined note")
        suite.expect([LuskoNetLocState.ok, .asking, .locating, .unknown].allSatisfy { L.note($0).isEmpty }, "no note while asking, locating or drawn")
        suite.expect(L.offersSettings(.denied) && L.offersSettings(.off) && !L.offersSettings(.unavailable) && !L.offersSettings(.declined), "Open Location Services only for denied and off")
    }

    private static func resolver(_ suite: TestSuite) {
        suite.expect(LuskoNetResolver.ttl == 600 && LuskoNetResolver.maxInFlight == 4, "ten minutes, four at once")

        let c = Counter()
        let r = LuskoNetResolver { a in
            c.enter()
            Thread.sleep(forTimeInterval: 0.04)
            c.leave()
            return "h\(a).test"
        }
        let ips = (1...12).map { ip("203.0.113.\($0)") }
        suite.expect(ips.allSatisfy { r.name($0) == nil }, "first ask: not known yet")
        suite.expect(waitFor { ips.allSatisfy { r.name($0) != nil } }, "all twelve resolve")
        suite.expect(r.name(ips[0]) == "h203.0.113.1.test", "the name")
        suite.expect(c.total == 12, "each address is looked up exactly once, got \(c.total)")
        suite.expect((2...4).contains(c.peak), "peak concurrency \(c.peak) must be within 2...4")
        suite.expect(r.recent.count == 12, "twelve recent lookups")
        suite.expect(waitFor { r.inFlight == 0 }, "the workers finish")

        let calls = Counter()
        // a ttl under a second was outlived by a loaded build host (12-12)
        let miss = LuskoNetResolver(ttl: 1.0) { _ in calls.bump(); return nil }
        let a = ip("198.51.100.7")
        suite.expect(miss.name(a) == nil, "a miss")
        suite.expect(waitFor { calls.total == 1 } && waitFor { miss.inFlight == 0 }, "asked once")
        for _ in 0..<5 { _ = miss.name(a) }
        suite.expect(calls.total == 1, "a name that did not resolve is not asked again within the ttl")
        suite.expect(miss.recent.isEmpty, "only names that resolved are listed")
        Thread.sleep(forTimeInterval: 1.1)
        _ = miss.name(a)
        suite.expect(waitFor { calls.total == 2 }, "after the ttl it is asked again")

        let idle = Counter()
        _ = LuskoNetResolver { _ in idle.bump(); return nil }
        Thread.sleep(forTimeInterval: 0.1)
        suite.expect(idle.total == 0, "a resolver with no callers makes no lookups (the view is closed)")
        suite.expect(LuskoNetResolver.reverseLookup(ip("0.0.0.0")) == nil, "the real resolver names nothing for the unspecified address")

        // Bounded: 2,050 distinct addresses never hold more than cacheCap answers.
        let many = LuskoNetResolver { _ in "x.test" }
        for i in 0..<2050 { _ = many.name(ip("20.\(i / 256).\(i % 256).1")) }
        suite.expect(waitFor { many.inFlight == 0 }, "the bulk lookups finish")
        _ = many.name(ip("21.200.0.1"))
        suite.expect(waitFor { many.inFlight == 0 }, "one more lookup finishes")
        suite.expect(many.cachedCount <= LuskoNetResolver.cacheCap, "cache stays within its cap, got \(many.cachedCount)")

        // Privacy: a read-only monitor must never touch the LAN (Local Network prompt): private, link-local, CGNAT,
        // multicast and loopback addresses are never looked up, and a .local name is never forward-confirmed.
        let asked = Counter()
        let guarded = LuskoNetResolver { _ in asked.bump(); return "x.test" }
        for a in ["192.168.1.5", "10.0.0.2", "169.254.1.1", "224.0.0.251", "100.64.1.1", "fe80::1", "ff02::fb", "fd00::1", "127.0.0.1"] {
            suite.expect(guarded.name(ip(a)) == nil, "\(a) has no name")
        }
        Thread.sleep(forTimeInterval: 0.2)
        suite.expect(asked.total == 0, "no lookup for a non-public address, got \(asked.total)")
        suite.expect(LuskoNetResolver.reverseLookup(ip("192.168.1.5")) == nil, "the real resolver skips a private address")
        suite.expect(!LuskoNetResolver.forwardConfirms("printer.local", ip("8.8.8.8")), ".local is never forward-confirmed")
        let rowsAsked = Counter()
        _ = LuskoNetRows.rows([LuskoNetSock(process: "x", pid: 1, proto: "tcp", local: ip("192.168.1.2"), lport: 5000,
                                            remote: ip("192.168.1.9"), rport: 443, state: "ESTABLISHED")],
                              locate: { _ in LuskoNetLocation() }, nameOf: { _ in rowsAsked.bump(); return nil })
        suite.expect(rowsAsked.total == 0, "rows never ask for a name of a LAN address")

        // A PTR name is shown only when it resolves back to the address.
        suite.expect(LuskoNetResolver.forwardConfirms("localhost", ip("127.0.0.1")), "localhost forward-confirms 127.0.0.1")
        suite.expect(!LuskoNetResolver.forwardConfirms("localhost", ip("8.8.8.8")), "a PTR claiming localhost for 8.8.8.8 is refused")
    }

    // MARK: Poller (a fake clock)

    private final class Clock {
        var now = 0.0
        var timers: [(id: Int, at: Double, fn: () -> Void)] = []
        var next = 0
        func schedule(_ delay: TimeInterval, _ fn: @escaping () -> Void) -> () -> Void {
            next += 1
            let id = next
            timers.append((id, now + delay, fn))
            return { [weak self] in self?.timers.removeAll { $0.id == id } }
        }
        /// Advance to `t`, firing what is due in order.
        func advance(to t: Double) {
            while let due = timers.filter({ $0.at <= t }).min(by: { $0.at < $1.at }) {
                timers.removeAll { $0.id == due.id }
                now = max(now, due.at)
                due.fn()
            }
            now = t
        }
    }

    private final class Rig {
        let clock = Clock()
        var visible = true
        var snapshots = 0, trafficAsks = 0
        var data: [Int] = [], traffic: [Int] = [], errors = 0
        var pendingSnapshots: [(String?) -> Void] = []
        var pendingTraffic: [(Int?) -> Void] = []
        var manual = false
        var fail = false
        lazy var poller = LuskoNetPoller<String, Int>(every: 1, trafficEvery: 5, hooks: .init(
            visible: { [unowned self] in visible },
            snapshot: { [unowned self] done in
                snapshots += 1
                if manual { pendingSnapshots.append(done) } else { done(fail ? nil : "s\(snapshots)") }
            },
            traffic: { [unowned self] done in
                trafficAsks += 1
                pendingTraffic.append(done)
            },
            onData: { [unowned self] _, tick in data.append(tick) },
            onTraffic: { [unowned self] t in traffic.append(t) },
            onError: { [unowned self] in errors += 1 },
            schedule: { [unowned self] d, f in clock.schedule(d, f) }))
    }

    private static func poller(_ suite: TestSuite) {
        let r = Rig()
        r.poller.start()
        r.clock.advance(to: 0)
        suite.expect(r.snapshots == 1 && r.data == [0], "the first snapshot is asked for at once")
        r.clock.advance(to: 3.5)
        suite.expect(r.snapshots == 4 && r.data == [0, 1, 2, 3], "one a second")

        r.visible = false
        r.clock.advance(to: 10)
        suite.expect(r.snapshots == 4 && r.poller.state.pending == false, "a hidden view schedules nothing")
        r.visible = true
        r.poller.start()
        r.clock.advance(to: 10)
        suite.expect(r.snapshots == 5, "start() resumes")

        r.poller.stop()
        r.clock.advance(to: 20)
        suite.expect(r.snapshots == 5 && !r.poller.state.pending, "stop() cancels the pending tick")
        r.poller.dispose()
        r.poller.start()
        r.clock.advance(to: 30)
        suite.expect(r.snapshots == 5, "after dispose() nothing ever runs again")

        // A slow snapshot is waited for, never overlapped; stop() drops its answer.
        let s = Rig()
        s.manual = true
        s.poller.start()
        s.clock.advance(to: 5)
        suite.expect(s.snapshots == 1 && s.poller.state.busy, "no second snapshot while the first runs")
        s.pendingSnapshots.removeFirst()("slow")
        suite.expect(s.data == [0], "its answer arrives")
        s.clock.advance(to: 6.5)
        suite.expect(s.snapshots == 2, "and the next follows a second later")
        s.poller.stop()
        s.pendingSnapshots.removeFirst()("late")
        suite.expect(s.data == [0], "an answer that comes after stop() is dropped")
        s.poller.start()
        s.clock.advance(to: 7)
        suite.expect(s.snapshots == 3, "start() after a dropped answer polls again")

        // Traffic: first tick and every 5th, beside the snapshots, one at a time, answered through onTraffic.
        let t = Rig()
        t.poller.start()
        t.clock.advance(to: 0)
        suite.expect(t.trafficAsks == 1, "traffic is asked on the first tick")
        t.clock.advance(to: 4)
        suite.expect(t.trafficAsks == 1 && t.snapshots == 5, "and it never holds a snapshot back")
        t.clock.advance(to: 5)
        suite.expect(t.trafficAsks == 1, "never two at once: the first is still running")
        t.pendingTraffic.removeFirst()(42)
        suite.expect(t.traffic == [42], "the answer arrives through onTraffic")
        t.clock.advance(to: 10)
        suite.expect(t.trafficAsks == 2, "asked again on the tenth tick")

        let e = Rig()
        e.fail = true
        e.poller.start()
        e.clock.advance(to: 2)
        suite.expect(e.errors == 3 && e.data.isEmpty, "a failed snapshot is an error, and polling carries on")
    }

    // MARK: Live commands

    private static func live(_ suite: TestSuite) {
        // The real tools, unprivileged. A sandboxed host may print only the headers, so this checks that the commands
        // run and parse without a crash, and that every row it returns is well formed.
        let snap = LuskoNetSource.shared.snapshot()
        suite.expect(snap != nil, "netstat answers")
        suite.expect(snap?.rows.allSatisfy { $0.pid > 0 && !$0.process.isEmpty && ($0.proto == "tcp" || $0.proto == "udp") } ?? false,
                     "every live row is well formed")
        suite.expect(LuskoNetCommand.run("/usr/bin/true", [], timeout: 5) == "", "a command that prints nothing gives an empty string")
        suite.expect(LuskoNetCommand.run("/bin/sleep", ["5"], timeout: 0.3) == nil, "a command past its limit is killed and gives nil")
        suite.expect(LuskoNetCommand.run("/nonexistent/tool", [], timeout: 1) == nil, "a missing tool gives nil")
    }
}
