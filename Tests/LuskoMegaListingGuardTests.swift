// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 (docs/lusko/WPH-MEGA-MOUNT.md §10.7, §11.4). The listing guard, against REAL loopback
// sockets: a fake SDK server on one side, a real HTTP client (`URLSession` through
// `LuskoMegaWebDavProbe`, and raw sockets) on the other. Called from `LuskoCloudMountTests.run`.
//
// The fake upstream behaves the way the SDK's server was measured to behave in M0b: a listing past
// 2 MiB sends part of its announced body and then nothing, and every response ends with the
// connection closed. What a fake cannot show (the real SDK server's bytes) is checked by the live check
// on the dev account (docs/lusko/WPH-MEGA-MOUNT.md §12).

import Foundation
import Darwin

enum LuskoMegaListingGuardTests {
    static func run(_ suite: TestSuite) {
        suite.run("MegaListingGuard.testASmallListingPassesThroughUnchanged") { testSmallListing(suite) }
        suite.run("MegaListingGuard.testAStalledOversizeListingBecomesA507WithinTheIdleTime") { testStalled(suite) }
        suite.run("MegaListingGuard.testASlowListingBelowTheCapIsWaitedFor") { testSlowBelowCap(suite) }
        suite.run("MegaListingGuard.testAWholeListingIsSentWithoutWaitingForTheClose") { testNoWaitForClose(suite) }
        suite.run("MegaListingGuard.testAPutBodyAndItsAnswerAreRelayedExactly") { testPut(suite) }
        suite.run("MegaListingGuard.testAGetIsStreamedNotHeld") { testGetStreams(suite) }
        suite.run("MegaListingGuard.testStoppingClosesTheSocketsOfOpenConnections") { testStopClosesConnections(suite) }
        suite.run("MegaListingGuard.testEachRequestOpensOneUpstreamConnection") { testOneUpstreamEach(suite) }
        suite.run("MegaListingGuard.testADeadUpstreamIsA502") { testDeadUpstream(suite) }
        suite.run("MegaListingGuard.testAStoppedGuardTakesNoLaterConnections") { testStoppedGuard(suite) }
        suite.run("MegaListingGuard.testThePortIsKeptAndTheListenerIsLoopbackOnly") { testPorts(suite) }
        suite.run("MegaListingGuard.testResponseCompletenessAndMethodParsing") { testParsing(suite) }
        suite.run("MegaListingGuard.testTheProbeAnd507") { testProbe507(suite) }
        suite.run("MegaListingGuard.testTheGuardedUrlIsIPv4LoopbackWithTheHandlePath") { testGuardedURL(suite) }
    }

    // MARK: A fake SDK server

    final class Upstream: @unchecked Sendable {
        let fd: Int32
        let port: UInt16
        private let handler: @Sendable (Int32) -> Void
        private let lock = NSLock()
        private var stopped = false
        private let ended = DispatchSemaphore(value: 0)
        private(set) var connections = 0

        init(handler: @escaping @Sendable (Int32) -> Void) {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            Darwin.listen(fd, 16)
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            self.fd = fd
            self.port = UInt16(bigEndian: address.sin_port)
            self.handler = handler
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            Thread.detachNewThread { [self] in
                defer { ended.signal() }
                while true {
                    var watched = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    _ = Darwin.poll(&watched, 1, 5)
                    lock.lock(); let over = stopped; lock.unlock()
                    if over { return }
                    let client = Darwin.accept(fd, nil, nil)
                    if client < 0 { continue }
                    _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                    lock.lock(); connections += 1; lock.unlock()
                    var yes: Int32 = 1
                    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
                    Thread.detachNewThread { handler(client); Darwin.close(client) }
                }
            }
        }

        /// Waits for the accept thread before closing: a number closed under it goes to the next socket
        /// opened (the guard's own listener), whose connections that thread would then take.
        func stop() {
            lock.lock(); stopped = true; lock.unlock()
            ended.wait()
            Darwin.close(fd)
        }
    }

    /// Reads a request (head and Content-Length body) from `fd`.
    static func readRequest(_ fd: Int32) -> (head: String, body: [UInt8]) {
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 65_536)
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        func headEnd() -> Int? {
            guard buffer.count >= 4 else { return nil }
            for index in 0...(buffer.count - 4) where buffer[index] == 13 && buffer[index + 1] == 10
                && buffer[index + 2] == 13 && buffer[index + 3] == 10 { return index }
            return nil
        }
        while headEnd() == nil {
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { return (String(decoding: buffer, as: UTF8.self), []) }
            buffer.append(contentsOf: chunk[0..<count])
        }
        let end = headEnd()!
        let head = String(decoding: buffer[0..<end], as: UTF8.self)
        var body = Array(buffer[(end + 4)...])
        let length = head.lowercased().split(separator: "\r\n").compactMap { line -> Int? in
            line.hasPrefix("content-length:") ? Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) : nil
        }.first ?? 0
        while body.count < length {
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { break }
            body.append(contentsOf: chunk[0..<count])
        }
        return (head, body)
    }

    static func send(_ fd: Int32, _ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            let sent = bytes[offset...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            if sent <= 0 { return }
            offset += sent
        }
    }

    static func send(_ fd: Int32, _ text: String) { send(fd, Array(text.utf8)) }

    /// One raw client: connects to `port`, sends `request`, optionally calls `during` after the first
    /// `firstBytes` of the response arrive, reads to EOF (or `limit` seconds).
    static func exchange(port: UInt16, request: [UInt8], limit: TimeInterval = 8)
        -> (response: [UInt8], firstByteAfter: TimeInterval, total: TimeInterval) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { return ([], 0, 0) }
        var timeout = timeval(tv_sec: Int(limit), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let started = Date()
        send(fd, request)
        var response: [UInt8] = []
        var first: TimeInterval = -1
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { break }
            if first < 0 { first = Date().timeIntervalSince(started) }
            response.append(contentsOf: chunk[0..<count])
        }
        return (response, max(first, 0), Date().timeIntervalSince(started))
    }

    static func request(_ method: String, _ path: String = "/ROOT/Docs", headers: String = "", body: [UInt8] = []) -> [UInt8] {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n\(headers)"
        if !body.isEmpty { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        return Array(head.utf8) + body
    }

    static func guardConfig(idle: TimeInterval = 0.4) -> LuskoMegaListingGuard.Config {
        LuskoMegaListingGuard.Config(stallIdle: idle, stalledBytes: 2_000_000, holdLimit: 20, holdBytes: 16 * 1024 * 1024, maxConnections: 32)
    }

    static func body(of response: [UInt8]) -> [UInt8] {
        for index in 0..<max(0, response.count - 3) where response[index] == 13 && response[index + 1] == 10
            && response[index + 2] == 13 && response[index + 3] == 10 { return Array(response[(index + 4)...]) }
        return []
    }

    static func pattern(_ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) } }

    // MARK: Tests

    private static func testSmallListing(_ suite: TestSuite) {
        let name = "MegaListingGuard.testASmallListingPassesThroughUnchanged"
        let xml = Array(String(repeating: "<D:response>x</D:response>", count: 50).utf8)
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            send(fd, "HTTP/1.1 207 Multi-Status\r\nContent-Length: \(xml.count)\r\nConnection: close\r\n\r\n")
            send(fd, xml)
        }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let result = exchange(port: port, request: request("PROPFIND", headers: "Depth: 1\r\n"))
        let text = String(decoding: result.response, as: UTF8.self)
        suite.expect(text.hasPrefix("HTTP/1.1 207 Multi-Status\r\n"), "\(name): the status is the SDK's own: \(text.prefix(30))")
        suite.expect(body(of: result.response) == xml, "\(name): the body is byte for byte")
        suite.expect(relay.tooLargeCount == 0 && relay.lastTooLarge == nil, "\(name): nothing was flagged")
    }

    private static func testStalled(_ suite: TestSuite) {
        let name = "MegaListingGuard.testAStalledOversizeListingBecomesA507WithinTheIdleTime"
        let quiet = DispatchSemaphore(value: 0)
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            // Announces 2,140,533 bytes, sends 2,097,035 and then nothing (M0b).
            send(fd, "HTTP/1.1 207 Multi-Status\r\nContent-Length: 2140533\r\nConnection: close\r\n\r\n")
            send(fd, pattern(2_097_035))
            _ = quiet.wait(timeout: .now() + 20)
        }
        defer { quiet.signal(); upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 0.4))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let result = exchange(port: port, request: request("PROPFIND", headers: "Depth: 1\r\n"), limit: 15)
        let text = String(decoding: result.response, as: UTF8.self)
        suite.expect(text.hasPrefix("HTTP/1.1 507 Insufficient Storage\r\n"), "\(name): the answer is a 507: \(text.prefix(40))")
        suite.expect(text.contains("X-Lusko-Reason: folder-too-large"), "\(name): and says why")
        suite.expect(result.total < 3, "\(name): within the idle time, not rclone's timeout: \(result.total) s")
        suite.expect(result.response.count < 500, "\(name): none of the truncated body is passed on: \(result.response.count) bytes")
        suite.expect(relay.tooLargeCount == 1 && relay.lastTooLarge != nil, "\(name): the event is recorded once")
        // The same folder through the real probe: a 507 is "too large", and it does not sit out the deadline.
        // The guard's own speed is bounded above, on a raw socket. This clock also covers URLSession and the
        // Swift task pool, which a busy Mac can hold for seconds, so it is read against a long deadline.
        let deadline: TimeInterval = 60
        let started = Date()
        let url = URL(string: "http://127.0.0.1:\(port)/ROOT/big")!
        let outcome = blockingProbe(url, timeout: deadline)
        let took = Date().timeIntervalSince(started)
        suite.expect(outcome == .folderTooLarge, "\(name): the probe reads it as folderTooLarge: \(outcome)")
        suite.expect(relay.tooLargeCount == 2, "\(name): because the guard answered it, a second stall: \(relay.tooLargeCount)")
        suite.expect(took < deadline / 2, "\(name): and does not wait for its own timeout: \(took) s")
    }

    private static func blockingProbe(_ url: URL, timeout: TimeInterval) -> LuskoMegaWebDavListing.Outcome {
        final class Box: @unchecked Sendable { var value: LuskoMegaWebDavListing.Outcome = .transportError }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task {
            box.value = await LuskoMegaWebDavProbe().listFolder(at: url, timeout: timeout)
            done.signal()
        }
        done.wait()
        return box.value
    }

    private static func testSlowBelowCap(_ suite: TestSuite) {
        let name = "MegaListingGuard.testASlowListingBelowTheCapIsWaitedFor"
        let xml = Array(String(repeating: "<D:response>y</D:response>", count: 40).utf8)
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            send(fd, "HTTP/1.1 207 Multi-Status\r\nContent-Length: \(xml.count)\r\nConnection: close\r\n\r\n")
            send(fd, Array(xml[0..<100]))
            Thread.sleep(forTimeInterval: 1.2)          // longer than the idle time, far below the cap
            send(fd, Array(xml[100...]))
        }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 0.4))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let result = exchange(port: port, request: request("PROPFIND"))
        suite.expect(String(decoding: result.response, as: UTF8.self).hasPrefix("HTTP/1.1 207"), "\(name): it is still a 207")
        suite.expect(body(of: result.response) == xml, "\(name): the whole body arrived")
        suite.expect(relay.tooLargeCount == 0, "\(name): a pause is not a stall unless the body passed the cap")
    }

    private static func testNoWaitForClose(_ suite: TestSuite) {
        let name = "MegaListingGuard.testAWholeListingIsSentWithoutWaitingForTheClose"
        let xml = Array(String(repeating: "<D:response>z</D:response>", count: 10).utf8)
        let release = DispatchSemaphore(value: 0)
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            send(fd, "HTTP/1.1 207 Multi-Status\r\nContent-Length: \(xml.count)\r\n\r\n")
            send(fd, xml)
            _ = release.wait(timeout: .now() + 6)       // keeps the connection open after a complete answer
        }
        defer { release.signal(); upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 3))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        send(fd, request("PROPFIND"))
        let started = Date()
        var got: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 8192)
        while body(of: got).count < xml.count {
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { break }
            got.append(contentsOf: chunk[0..<count])
        }
        let elapsed = Date().timeIntervalSince(started)
        suite.expect(body(of: got) == xml, "\(name): the body arrived whole")
        suite.expect(elapsed < 1.5, "\(name): without waiting for the close or the idle time: \(elapsed) s")
    }

    private static func testPut(_ suite: TestSuite) {
        let name = "MegaListingGuard.testAPutBodyAndItsAnswerAreRelayedExactly"
        final class Seen: @unchecked Sendable { var head = ""; var body: [UInt8] = [] }
        let seen = Seen()
        let upstream = Upstream { fd in
            let (head, payload) = readRequest(fd)
            seen.head = head
            seen.body = payload
            Thread.sleep(forTimeInterval: 0.6)           // a PUT is answered only when the upload is done
            send(fd, "HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        }
        defer { upstream.stop() }
        // The idle time is shorter than the answer's delay: a PUT must not be timed by the guard.
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 0.2))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let payload = pattern(3 * 1024 * 1024 + 17)
        let result = exchange(port: port, request: request("PUT", "/ROOT/Docs/a.bin", body: payload), limit: 10)
        suite.expect(String(decoding: result.response, as: UTF8.self).hasPrefix("HTTP/1.1 201 Created"),
                     "\(name): the 201 comes back: \(String(decoding: result.response.prefix(24), as: UTF8.self))")
        suite.expect(seen.body == payload, "\(name): the 3 MiB body reached the SDK byte for byte (\(seen.body.count))")
        suite.expect(seen.head.hasPrefix("PUT /ROOT/Docs/a.bin HTTP/1.1"), "\(name): and the request line is unchanged")
        suite.expect(result.total >= 0.55, "\(name): the answer was not cut short: \(result.total) s")
        suite.expect(relay.tooLargeCount == 0, "\(name): a slow PUT is never a stalled listing")
    }

    private static func testGetStreams(_ suite: TestSuite) {
        let name = "MegaListingGuard.testAGetIsStreamedNotHeld"
        let part = pattern(200_000)
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            send(fd, "HTTP/1.1 206 Partial Content\r\nContent-Length: \(part.count * 2)\r\nConnection: close\r\n\r\n")
            send(fd, part)
            Thread.sleep(forTimeInterval: 1.0)
            send(fd, part)
        }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 0.3))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let result = exchange(port: port, request: request("GET", "/ROOT/big.bin", headers: "Range: bytes=0-399999\r\n"))
        suite.expect(result.firstByteAfter < 0.6, "\(name): the first bytes arrive while the SDK is still sending: \(result.firstByteAfter) s")
        suite.expect(body(of: result.response) == part + part, "\(name): and all of them arrive intact")
        suite.expect(result.total >= 0.95, "\(name): the pause was real")
    }

    private static func testDeadUpstream(_ suite: TestSuite) {
        let name = "MegaListingGuard.testADeadUpstreamIsA502"
        // tcpmux: nothing listens there, and the system never hands a port this low to anyone who asks for a
        // free one. A port just freed would be a guess, and one bound but not listening does not refuse.
        let deadPort: UInt16 = 1
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        guard let port = try? relay.start(upstreamPort: deadPort, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let result = exchange(port: port, request: request("PROPFIND"))
        suite.expect(String(decoding: result.response, as: UTF8.self).hasPrefix("HTTP/1.1 502 Bad Gateway"),
                     "\(name): a refused upstream is a 502, not a hang: \(String(decoding: result.response.prefix(24), as: UTF8.self))")
        suite.expect(result.total < 3, "\(name): and quick")
    }

    private static func testOneUpstreamEach(_ suite: TestSuite) {
        let name = "MegaListingGuard.testEachRequestOpensOneUpstreamConnection"
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            send(fd, "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n")
        }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        var answered = 0
        for _ in 0..<5 {
            let result = exchange(port: port, request: request("MKCOL"))
            if String(decoding: result.response, as: UTF8.self).hasPrefix("HTTP/1.1 204") { answered += 1 }
        }
        usleep(100_000)
        // A second connection per request is one nothing ever closes.
        suite.expect(answered == 5 && upstream.connections == 5, "\(name): five requests, five connections (\(answered) answered, \(upstream.connections) opened)")
    }

    private static func openSockets() -> Int {
        (0..<getdtablesize()).reduce(0) { count, fd in
            var info = stat()
            return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK ? count + 1 : count
        }
    }

    private static func testStopClosesConnections(_ suite: TestSuite) {
        let name = "MegaListingGuard.testStoppingClosesTheSocketsOfOpenConnections"
        let arrived = DispatchSemaphore(value: 0)
        // Never answers: each connection is still open when the guard stops.
        let upstream = Upstream { fd in
            _ = readRequest(fd)
            arrived.signal()
            var byte: UInt8 = 0
            while Darwin.recv(fd, &byte, 1, 0) > 0 {}
        }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig(idle: 3))
        guard let port = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        defer { relay.stop() }
        let before = openSockets()
        var clients: [Int32] = []
        for _ in 0..<10 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            send(fd, request("PROPFIND"))
            clients.append(fd)
        }
        var reached = 0
        for _ in 0..<10 where arrived.wait(timeout: .now() + 5) == .success { reached += 1 }
        suite.expect(reached == 10, "\(name): all ten connections are through to the SDK side (\(reached))")
        relay.stop()
        for fd in clients { Darwin.close(fd) }
        // The listener is gone too, so nothing the guard or these connections opened is left.
        let deadline = Date().addingTimeInterval(5)
        while openSockets() >= before, Date() < deadline { usleep(20_000) }
        let after = openSockets()
        suite.expect(after < before, "\(name): no socket is left behind (\(before) before the connections, \(after) after the stop)")
    }

    private static func testStoppedGuard(_ suite: TestSuite) {
        let name = "MegaListingGuard.testAStoppedGuardTakesNoLaterConnections"
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        var started = 0, answered = 0
        for round in 0..<200 {
            guard (try? relay.start(upstreamPort: 9, preferredPort: nil)) != nil else { continue }
            started += 1
            // Stopped before the accept thread has got going, and once it is waiting in accept.
            if round % 2 == 1 { usleep(500) }
            relay.stop()
            // The next socket opened gets the number the guard's listener had.
            let next = Upstream { fd in _ = readRequest(fd); send(fd, "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n") }
            let result = exchange(port: next.port, request: request("PROPFIND"))
            if String(decoding: result.response, as: UTF8.self).hasPrefix("HTTP/1.1 204") { answered += 1 }
            next.stop()
        }
        suite.expect(started == 200, "\(name): every round started a guard: \(started)")
        suite.expect(answered == 200, "\(name): every connection to the next listener reached it: \(answered) of 200")
    }

    private static func testPorts(_ suite: TestSuite) {
        let name = "MegaListingGuard.testThePortIsKeptAndTheListenerIsLoopbackOnly"
        let upstream = Upstream { fd in _ = readRequest(fd); send(fd, "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n") }
        defer { upstream.stop() }
        let relay = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        guard let first = try? relay.start(upstreamPort: upstream.port, preferredPort: nil) else {
            suite.expect(false, "\(name): the guard did not start"); return
        }
        suite.expect(first > 0 && relay.port == first, "\(name): it reports its port: \(first)")
        suite.expect((try? relay.start(upstreamPort: upstream.port, preferredPort: nil)) == first,
                     "\(name): starting a running guard for the same upstream changes nothing")
        // Another upstream port (the SDK server restarted): the guard keeps the port the remote holds.
        let other = Upstream { fd in _ = readRequest(fd); send(fd, "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n") }
        defer { other.stop() }
        suite.expect((try? relay.start(upstreamPort: other.port, preferredPort: nil)) == first,
                     "\(name): a new upstream keeps the old guard port")
        relay.stop()
        suite.expect(relay.port == nil, "\(name): stop closes it")
        // The recorded port after a crash.
        suite.expect((try? relay.start(upstreamPort: upstream.port, preferredPort: first)) == first,
                     "\(name): the recorded port is bound again")
        // A taken preferred port falls back to another.
        let rival = LuskoMegaListingGuard(upstreamHosts: ["127.0.0.1"], config: guardConfig())
        let moved = try? rival.start(upstreamPort: upstream.port, preferredPort: first)
        suite.expect(moved != nil && moved != first, "\(name): a taken port gives another: \(String(describing: moved))")
        rival.stop()
        // Loopback only: the listener's address is 127.0.0.1.
        let probe = socket(AF_INET, SOCK_STREAM, 0)
        defer { Darwin.close(probe) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = first.bigEndian
        address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
        let loopback = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        suite.expect(loopback == 0, "\(name): it answers on 127.0.0.1")
        let listing = shell("/usr/sbin/lsof", ["-nP", "-iTCP:\(first)", "-sTCP:LISTEN"])
        suite.expect(listing.contains("127.0.0.1:\(first)") && !listing.contains("*:\(first)"),
                     "\(name): lsof shows a 127.0.0.1 listener and no wildcard one: \(listing.split(separator: "\n").last ?? "")")
        relay.stop()
    }

    private static func shell(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func testParsing(_ suite: TestSuite) {
        let name = "MegaListingGuard.testResponseCompletenessAndMethodParsing"
        func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }
        let sized = "HTTP/1.1 207 X\r\nContent-Length: 5\r\n\r\n"
        suite.expect(!LuskoMegaListingGuard.isComplete(bytes(sized + "abcd")), "\(name): 4 of 5 bytes is not whole")
        suite.expect(LuskoMegaListingGuard.isComplete(bytes(sized + "abcde")), "\(name): 5 of 5 is whole")
        suite.expect(!LuskoMegaListingGuard.isComplete(bytes("HTTP/1.1 207 X\r\nContent-Len")), "\(name): half a header is not whole")
        suite.expect(LuskoMegaListingGuard.isComplete(bytes("HTTP/1.1 207 X\r\ncontent-length: 0\r\n\r\n")), "\(name): header case is ignored")
        suite.expect(!LuskoMegaListingGuard.isComplete(bytes("HTTP/1.1 207 X\r\nConnection: close\r\n\r\nabc")),
                     "\(name): no length means wait for the close")
        let chunked = "HTTP/1.1 207 X\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n"
        suite.expect(!LuskoMegaListingGuard.isComplete(bytes(chunked)), "\(name): a chunked body is open until the last chunk")
        suite.expect(LuskoMegaListingGuard.isComplete(bytes(chunked + "0\r\n\r\n")), "\(name): and whole after it")
        suite.expect(LuskoMegaListingGuard.method(of: bytes("propfind /a HTTP/1.1\r\n\r\n")) == "PROPFIND", "\(name): the method is upper-cased")
        suite.expect(LuskoMegaListingGuard.method(of: bytes("PUT /a HTTP/1.1\r\n\r\n")) == "PUT", "\(name): PUT")
        suite.expect(LuskoMegaListingGuard.method(of: []) == "", "\(name): nothing parses to nothing")
    }

    private static func testProbe507(_ suite: TestSuite) {
        let name = "MegaListingGuard.testTheProbeAnd507"
        typealias L = LuskoMegaWebDavListing
        suite.expect(L.classify(.init(status: 507, bytesReceived: 0, entries: 0, timedOut: false)) == .folderTooLarge,
                     "\(name): a 507 is folderTooLarge")
        suite.expect(L.classify(.init(status: 500, bytesReceived: 0, entries: 0, timedOut: false)) == .failed(status: 500),
                     "\(name): any other status still fails as itself")
        suite.expect(L.classify(.init(status: 207, bytesReceived: 900, entries: 4, timedOut: false)) == .listed(entries: 4),
                     "\(name): a 207 still lists")
    }

    private static func testGuardedURL(_ suite: TestSuite) {
        let name = "MegaListingGuard.testTheGuardedUrlIsIPv4LoopbackWithTheHandlePath"
        let url = LuskoMegaWebDavURL.guardedURL(fromSDKLink: "http://[::1]:49389/AbCd1234", sdkPort: 49_389, guardPort: 50_100)
        suite.expect(url?.absoluteString == "http://127.0.0.1:50100/AbCd1234", "\(name): got \(url?.absoluteString ?? "nil")")
        suite.expect(LuskoMegaWebDavURL.guardedURL(fromSDKLink: "http://[::1]:49389/x", sdkPort: 49_000, guardPort: 1) == nil,
                     "\(name): a link on another port is refused")
        suite.expect(LuskoMegaWebDavURL.guardedURL(fromSDKLink: "http://evil.example:49389/x", sdkPort: 49_389, guardPort: 1) == nil,
                     "\(name): a non-loopback host is refused")
        suite.expect(LuskoMegaWebDavURL.guardedURL(fromSDKLink: "https://[::1]:49389/x", sdkPort: 49_389, guardPort: 1) == nil,
                     "\(name): https is refused")
        suite.expect(LuskoMegaWebDavURL.guardedURL(fromSDKLink: "http://u:p@[::1]:49389/x", sdkPort: 49_389, guardPort: 1) == nil,
                     "\(name): credentials are refused")
    }
}
