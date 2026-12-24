// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 (docs/lusko/WPH-MEGA-MOUNT.md §10.7, §11.4). The listing guard: a loopback relay between
// rclone and the MEGA SDK's WebDAV server.
//
// WHY. The SDK answers a folder listing (PROPFIND) through a 2 MiB streaming buffer. Past that cap it
// sends part of the body and then nothing, for ever (M0b: 2,097,035 of 2,140,533 bytes). rclone waits
// for the rest until its idle timeout, and `override.timeout` is 15 minutes because a PUT is answered
// only when the upload to MEGA has finished. So the mount would hang on a big folder for 15 minutes.
//
// WHAT. Every connection from rclone passes through here. A PROPFIND response is held until it is
// complete (the SDK closes the connection after each response) and then sent on. If the SDK goes quiet
// for `stallIdle` seconds after the body passed `stalledBytes`, the guard answers `507 Insufficient
// Storage` instead and records the event. rclone does not retry a 507, so the listing fails at once
// with an I/O error, and the engine shows "folder too large". Every other request (PUT, Range GET,
// MKCOL, MOVE, DELETE) is relayed byte for byte with no timing of its own.
//
// SECURITY. The guard listens on 127.0.0.1 only and forwards to the SDK's own loopback listener, so it
// exposes exactly what the SDK server already exposes to a local process (§4). It adds no credential
// and reads none. It never logs a path, a header or a body.
//
// TEST-LINKED. Foundation and Darwin sockets only.

import Foundation
import Darwin

final class LuskoMegaListingGuard: @unchecked Sendable {
    struct Config: Equatable, Sendable {
        /// Quiet time after which a PROPFIND response that is past the cap counts as stalled.
        var stallIdle: TimeInterval = 3
        /// A stalled body this long is the SDK's cap (M0b stalled at 2,097,035 bytes).
        var stalledBytes = LuskoMegaWebDavListing.stalledTooLargeBytes
        /// The longest a PROPFIND response is held while it is still arriving, then it is let through.
        var holdLimit: TimeInterval = 120
        /// Past this many held bytes the response is let through as it comes.
        var holdBytes = 16 * 1024 * 1024
        var maxConnections = 128
    }

    static let tooLargeResponse = "HTTP/1.1 507 Insufficient Storage\r\nContent-Length: 0\r\nConnection: close\r\n"
        + "X-Lusko-Reason: folder-too-large\r\n\r\n"
    static let badGatewayResponse = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"

    private let upstreamHosts: [String]
    private let config: Config
    private let lock = NSLock()
    private var listener: Listener?
    private var upstreamPort: UInt16 = 0
    private var open: Set<Int32> = []
    private var tooLarge: Date?
    private var tooLargeEvents = 0

    /// `upstreamHosts` are tried in order. The SDK binds `[::1]` (§10.3); 127.0.0.1 is the fallback.
    init(upstreamHosts: [String] = ["::1", "127.0.0.1"], config: Config = Config()) {
        self.upstreamHosts = upstreamHosts
        self.config = config
    }

    deinit { stop() }

    // MARK: Lifecycle

    /// Starts relaying to the SDK server on `upstreamPort`. Binds `preferredPort` on 127.0.0.1 when it is
    /// free (the port the remote rclone already holds), else any free port. Returns the bound port. A
    /// running guard for the same upstream is returned as it is.
    func start(upstreamPort: UInt16, preferredPort: UInt16?) throws -> UInt16 {
        lock.lock()
        let previous = listener.flatMap { Self.boundPort(of: $0.fd) }
        if listener != nil, self.upstreamPort == upstreamPort, let port = previous {
            lock.unlock()
            return port
        }
        lock.unlock()
        stop()
        // The SDK server came back on another port: the guard keeps the port the remote's URL holds.
        let preferredPort = preferredPort ?? previous

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LuskoMegaError.network }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        func bindTo(_ port: UInt16) -> Bool {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }
        var bound = false
        if let preferredPort, preferredPort > 0 { bound = bindTo(preferredPort) }
        if !bound { bound = bindTo(0) }
        guard bound, Darwin.listen(fd, 64) == 0, let port = Self.boundPort(of: fd), let listening = Listener(fd: fd) else {
            Darwin.close(fd)
            throw LuskoMegaError.network
        }
        lock.lock()
        listener = listening
        self.upstreamPort = upstreamPort
        lock.unlock()
        // Plain threads: every connection blocks in recv/send, which a dispatch pool is not for.
        Thread.detachNewThread { [self] in listening.run { accepted($0, on: listening) } }
        return port
    }

    /// The listening port is closed and free again when this returns.
    func stop() {
        lock.lock()
        let stopping = listener
        listener = nil
        // Only shut down here, which wakes each connection's thread; that thread closes it (`finish`). Under the lock,
        // so none of these numbers is closed and given to another socket in between.
        for connection in open {
            Darwin.shutdown(connection, SHUT_RDWR)
        }
        lock.unlock()
        stopping?.close()
    }

    /// The bound port while the guard runs.
    var port: UInt16? {
        lock.lock(); defer { lock.unlock() }
        return listener.flatMap { Self.boundPort(of: $0.fd) }
    }

    /// When a listing last stalled past the cap, and how many have.
    var lastTooLarge: Date? { lock.lock(); defer { lock.unlock() }; return tooLarge }
    var tooLargeCount: Int { lock.lock(); defer { lock.unlock() }; return tooLargeEvents }

    // MARK: Accept

    /// One listening socket and the thread that accepts on it. Only that thread closes the descriptor:
    /// closed from another one, its number can go to the next socket anyone opens while the thread is
    /// still on its way into `accept`, and the thread would then take that socket's connections.
    private final class Listener: @unchecked Sendable {
        let fd: Int32
        private let wakeRead: Int32
        private let wakeWrite: Int32
        private let closed = DispatchSemaphore(value: 0)

        init?(fd: Int32) {
            var ends: [Int32] = [-1, -1]
            guard pipe(&ends) == 0 else { return nil }   // the caller still owns `fd` and closes it
            self.fd = fd
            wakeRead = ends[0]
            wakeWrite = ends[1]
            // A connection that is gone again before `accept` must not leave the thread blocked there.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        }

        /// Accepts until `close`, then closes the socket.
        func run(_ accepted: (Int32) -> Void) {
            var watched = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0)]
            while true {
                if Darwin.poll(&watched, 2, -1) < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if watched[1].revents != 0 { break }
                let client = Darwin.accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED || errno == EAGAIN { continue }
                    break
                }
                // An accepted socket inherits the listener's flags; the relay reads and writes blocking.
                _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                accepted(client)
            }
            // After a failure the socket is still held until `close`.
            while Darwin.poll(&watched[1], 1, -1) < 0 && errno == EINTR {}
            Darwin.close(fd)
            closed.signal()
        }

        /// Ends `run` and returns once the socket is closed. Called once.
        func close() {
            var byte: UInt8 = 0
            _ = Darwin.write(wakeWrite, &byte, 1)
            closed.wait()
            Darwin.close(wakeRead)
            Darwin.close(wakeWrite)
        }
    }

    private func accepted(_ client: Int32, on listening: Listener) {
        lock.lock()
        let accepting = listener === listening && open.count < config.maxConnections
        if accepting { open.insert(client) }
        lock.unlock()
        guard accepting else { Darwin.close(client); return }
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        // Held until the connection is served: its socket is closed there.
        Thread.detachNewThread { [self] in serve(client) }
    }

    // MARK: One connection

    private func serve(_ client: Int32) {
        defer { finish(client) }
        guard let (head, rest) = Self.readHead(client) else { return }
        let method = Self.method(of: head)
        let upstreamPort: UInt16 = { lock.lock(); defer { lock.unlock() }; return self.upstreamPort }()
        // A plain loop: `lazy.compactMap(…).first` calls the closure again for the element it found, and that second socket is never closed.
        var connected: Int32?
        for host in upstreamHosts where connected == nil { connected = Self.connectLoopback(host: host, port: upstreamPort) }
        guard let upstream = connected else {
            Self.sendAll(client, Array(Self.badGatewayResponse.utf8))
            return
        }
        lock.lock(); open.insert(upstream); lock.unlock()
        defer { finish(upstream) }
        guard Self.sendAll(upstream, head + rest) else { return }

        let uploader = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            // Whatever else the client sends (a PUT body), straight on to the SDK.
            Self.pump(from: client, to: upstream)
            Darwin.shutdown(upstream, SHUT_WR)
            uploader.signal()
        }
        if method == "PROPFIND" {
            relayListing(from: upstream, to: client)
        } else {
            Self.pump(from: upstream, to: client)
        }
        Darwin.shutdown(client, SHUT_RDWR)
        Darwin.shutdown(upstream, SHUT_RDWR)
        uploader.wait()
    }

    private func finish(_ fd: Int32) {
        lock.lock()
        let wasOpen = open.remove(fd) != nil
        lock.unlock()
        if wasOpen { Darwin.close(fd) }
    }

    /// Holds a listing until it is whole, then sends it; or answers 507 when it stalls past the cap.
    private func relayListing(from upstream: Int32, to client: Int32) {
        var held: [UInt8] = []
        let started = Date()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            var descriptor = pollfd(fd: upstream, events: Int16(POLLIN), revents: 0)
            let waitMilliseconds = Int32(max(1, config.stallIdle * 1000))
            let ready = Darwin.poll(&descriptor, 1, waitMilliseconds)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                // Quiet. Past the cap that is the SDK's stall; below it, a slow answer is let finish.
                if held.count >= config.stalledBytes {
                    noteTooLarge()
                    Self.sendAll(client, Array(Self.tooLargeResponse.utf8))
                    return
                }
                if Date().timeIntervalSince(started) > config.holdLimit { break }
                continue
            }
            let count = Darwin.recv(upstream, &chunk, chunk.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            if count == 0 { break }                      // the SDK closes after each response
            held.append(contentsOf: chunk[0..<count])
            // A response that says how long it is, and has arrived whole, is sent without waiting for the close.
            if Self.isComplete(held) { break }
            if held.count > config.holdBytes {
                // Far past anything the SDK sends for a listing: stop holding, relay the rest as it comes.
                Self.sendAll(client, held)
                Self.pump(from: upstream, to: client)
                return
            }
        }
        if !held.isEmpty { Self.sendAll(client, held) }
    }

    private func noteTooLarge() {
        lock.lock()
        tooLarge = Date()
        tooLargeEvents += 1
        lock.unlock()
    }

    // MARK: Sockets

    private static func boundPort(of fd: Int32) -> UInt16? {
        guard fd >= 0 else { return nil }
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard status == 0 else { return nil }
        return UInt16(bigEndian: address.sin_port)
    }

    /// Reads up to the end of the request head. nil when the client sent nothing usable.
    private static func readHead(_ fd: Int32) -> (head: [UInt8], rest: [UInt8])? {
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 8192)
        let terminator: [UInt8] = [13, 10, 13, 10]
        // A client that connects and says nothing is not held for ever.
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        while buffer.count < 64 * 1024 {
            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { return nil }
            buffer.append(contentsOf: chunk[0..<count])
            if let end = indexOf(terminator, in: buffer) {
                var none = timeval(tv_sec: 0, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
                let split = end + terminator.count
                return (Array(buffer[0..<split]), Array(buffer[split...]))
            }
        }
        return nil
    }

    private static func indexOf(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for start in 0...(haystack.count - needle.count) where haystack[start] == needle[0] {
            if Array(haystack[start..<(start + needle.count)]) == needle { return start }
        }
        return nil
    }

    /// True once an HTTP response in `bytes` is whole: its Content-Length has arrived, or its chunked
    /// body has ended. A response with neither is whole only when the connection closes.
    static func isComplete(_ bytes: [UInt8]) -> Bool {
        guard let end = indexOf([13, 10, 13, 10], in: bytes) else { return false }
        let bodyStart = end + 4
        let headers = String(decoding: bytes[0..<end], as: UTF8.self).lowercased()
        for line in headers.split(separator: "\r\n") {
            if line.hasPrefix("content-length:"),
               let length = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) {
                return bytes.count - bodyStart >= length
            }
            if line.hasPrefix("transfer-encoding:"), line.contains("chunked") {
                return bytes.count >= bodyStart + 5 && Array(bytes.suffix(5)) == [48, 13, 10, 13, 10]
            }
        }
        return false
    }

    static func method(of head: [UInt8]) -> String {
        let line = head.prefix { $0 != 13 && $0 != 10 }
        let first = line.prefix { $0 != 32 }
        return String(decoding: first, as: UTF8.self).uppercased()
    }

    private static func connectLoopback(host: String, port: UInt16) -> Int32? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &result) == 0, let info = result else { return nil }
        defer { freeaddrinfo(result) }
        let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 else {
            Darwin.close(fd)
            return nil
        }
        var none = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    @discardableResult
    private static func sendAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let sent = bytes[offset...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            if sent < 0 {
                if errno == EINTR { continue }
                return false
            }
            if sent == 0 { return false }
            offset += sent
        }
        return true
    }

    /// Copies until `source` ends or either side fails.
    private static func pump(from source: Int32, to destination: Int32) {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = Darwin.recv(source, &chunk, chunk.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return
            }
            if count == 0 { return }
            var offset = 0
            while offset < count {
                let sent = chunk[offset..<count].withUnsafeBytes { Darwin.send(destination, $0.baseAddress, $0.count, 0) }
                if sent < 0 {
                    if errno == EINTR { continue }
                    return
                }
                offset += sent
            }
        }
    }
}
