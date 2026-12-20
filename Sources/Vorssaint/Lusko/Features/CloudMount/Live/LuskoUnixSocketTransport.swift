// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. HTTP over AF_UNIX for the rc API (docs/lusko/WPH-CLOUD-MOUNT.md
// §7.2). URLSession cannot connect to a unix socket, so this is a POSIX socket
// that writes the bytes `LuskoRcHTTP` frames and returns what it parses. APP-ONLY
// (`Live/`): the framing and the error mapping are the tested, pure half.
//
// One connection per call, `Connection: close`, a deadline on every read and write.
// Nothing here can block longer than `timeout`, so a stopped rcd cannot hang the caller.

import Foundation
import Darwin

final class LuskoUnixSocketTransport: LuskoRcTransport {
    let socketPath: String
    private let user: String
    private let password: String
    private let timeout: TimeInterval

    init(socketPath: String, user: String, password: String, timeout: TimeInterval = 5) {
        self.socketPath = socketPath
        self.user = user
        self.password = password
        self.timeout = timeout
    }

    /// The same endpoint and credentials with another deadline.
    func withTimeout(_ seconds: TimeInterval) -> LuskoUnixSocketTransport {
        LuskoUnixSocketTransport(socketPath: socketPath, user: user, password: password, timeout: seconds)
    }

    func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue {
        let body = try request.body()
        let bytes = LuskoRcHTTP.request(method: request.method, body: body, user: user, password: password)
        guard let raw = exchange(bytes) else { throw LuskoRcHTTP.unreachable }
        guard let response = try? LuskoRcHTTP.parse(raw) else { throw LuskoRcHTTP.unreachable }
        return try LuskoRcHTTP.decode(response)
    }

    /// Writes `bytes` and reads to end of stream. nil on any socket failure or timeout.
    private func exchange(_ bytes: Data) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let pathBytes = Array(socketPath.utf8CString)
        guard pathBytes.count <= capacity else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { dest in
                for (offset, byte) in pathBytes.enumerated() { dest[offset] = byte }
            }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        let deadline = Date().addingTimeInterval(timeout)
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { buffer in
                write(fd, buffer.baseAddress! + sent, bytes.count - sent)
            }
            if n < 0 { if errno == EINTR { continue }; return nil }
            sent += n
        }

        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while Date() < deadline {
            let n = read(fd, &chunk, chunk.count)
            if n > 0 { received.append(chunk, count: n); continue }
            if n == 0 { return received }
            if errno == EINTR { continue }
            return nil   // EAGAIN is the receive timeout; anything else is a broken socket
        }
        return nil
    }
}
