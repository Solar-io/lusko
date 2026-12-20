// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md section 3.1). One HTTP exchange over an AF_UNIX stream socket, bounded by a
// deadline. Blocking on purpose: Writer's callers are synchronous and time-boxed, and a socket with a deadline is
// smaller than Network.framework's asynchronous NWEndpoint.unix. Foundation only, so the test binary exercises it
// against a real socket (timeout, refusal, chunked bodies) rather than a stand-in.

import Foundation

enum LuskoWriterUnixSocket {
    enum Exchange {
        case response(LuskoWriterEngineWire.Response)
        case timedOut
        case failed
    }

    /// One request, one response, on a fresh connection, within `timeout` seconds in total.
    static func exchange(socketPath: String, request: Data, timeout: TimeInterval) -> Exchange {
        let deadline = Date().addingTimeInterval(timeout)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failed }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return .failed }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, c) in pathBytes.enumerated() { raw[i] = UInt8(bitPattern: c) }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return .failed }

        func wait(for events: Int16) -> Bool? {   // true = ready, false = timed out, nil = error
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return false }
            var item = pollfd(fd: fd, events: events, revents: 0)
            let r = poll(&item, 1, Int32(max(1, min(remaining * 1000, 60_000))))
            if r < 0 { return errno == EINTR ? true : nil }
            return r > 0 ? true : false
        }

        var sent = 0
        request.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            while sent < request.count {
                guard wait(for: Int16(POLLOUT)) == true else { return }
                let n = write(fd, raw.baseAddress!.advanced(by: sent), request.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
        guard sent == request.count else { return deadline.timeIntervalSinceNow <= 0 ? .timedOut : .failed }

        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            if let parsed = LuskoWriterEngineWire.parseResponse(received, atEOF: false) { return .response(parsed) }
            switch wait(for: Int16(POLLIN)) {
            case .none: return .failed
            case .some(false): return .timedOut
            case .some(true): break
            }
            let n = read(fd, &buffer, buffer.count)
            if n < 0 { if errno == EINTR || errno == EAGAIN { continue }; return .failed }
            if n == 0 {
                if let parsed = LuskoWriterEngineWire.parseResponse(received, atEOF: true) { return .response(parsed) }
                return .failed
            }
            received.append(buffer, count: n)
        }
    }
}
