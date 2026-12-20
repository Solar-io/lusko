// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.4 test support: a loopback HTTP/HTTPS server (Network.framework) whose replies a test scripts.
// TLS uses a self-signed certificate generated once per run with /usr/bin/openssl; the downloader's
// test-only trust override accepts it. Nothing here listens beyond 127.0.0.1's ephemeral ports in-process.

import Foundation
import Network
import Security

final class LoopbackServer {
    struct Request {
        var method: String
        var path: String
        var headers: [String: String]   // lowercased names
    }
    struct Reply {
        var status = 200
        var headers: [(String, String)] = []
        var body = Data()
        /// Content-Length to announce; nil = body.count.
        var declaredLength: Int?
        /// Send only this many body bytes, then close (a truncated body).
        var sendOnly: Int?
        /// Pause between 64 KiB slices, so a cancel can land mid-body.
        var slowSliceDelay: TimeInterval = 0
    }

    private let listener: NWListener
    private let lock = NSLock()
    private var seen: [Request] = []
    private let queue = DispatchQueue(label: "loopback-server")
    var handler: (Request) -> Reply = { _ in Reply(status: 404) }
    private(set) var port: UInt16 = 0
    let isTLS: Bool

    var requests: [Request] { lock.withLock { seen } }

    init(tls: Bool) throws {
        isTLS = tls
        let params: NWParameters
        if tls {
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(options.securityProtocolOptions,
                                                    sec_identity_create(try LoopbackServer.identity())!)
            params = NWParameters(tls: options)
        } else {
            params = NWParameters.tcp
        }
        listener = try NWListener(using: params, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [unowned self] connection in self.accept(connection) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let p = listener.port else {
            throw NSError(domain: "LoopbackServer", code: 1)
        }
        port = p.rawValue
    }

    /// A server for a test, or nil after recording why there is none. Making the
    /// TLS identity imports a certificate into the keychain, which a headless
    /// session with a locked keychain refuses; that is the machine, not the
    /// downloader, so it is reported as a skip. Any other error fails the test
    /// with its text.
    static func make(tls: Bool, _ suite: TestSuite) -> LoopbackServer? {
        do {
            return try LoopbackServer(tls: tls)
        } catch let error as NSError {
            print("  LOOPBACK \(error.domain) \(error.code)")
            suite.expect(false, "no loopback server: \(error.domain) \(error.code)")
            return nil
        }
    }

    func stop() { listener.cancel() }

    func url(_ path: String, host: String = "127.0.0.1") -> String {
        "\(isTLS ? "https" : "http")://\(host):\(port)\(path)"
    }

    // MARK: connection handling

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        readRequest(c, buffer: Data())
    }

    private func readRequest(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [unowned self] data, _, complete, error in
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(c, head: String(decoding: buf[buf.startIndex..<end.lowerBound], as: UTF8.self))
            } else if complete || error != nil {
                c.cancel()
            } else {
                self.readRequest(c, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                headers[line[line.startIndex..<colon].lowercased()] =
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let request = Request(method: first.first.map(String.init) ?? "", path: first.count > 1 ? String(first[1]) : "", headers: headers)
        lock.withLock { seen.append(request) }
        let reply = handler(request)

        var out = "HTTP/1.1 \(reply.status) X\r\n"
        for (k, v) in reply.headers { out += "\(k): \(v)\r\n" }
        out += "Content-Length: \(reply.declaredLength ?? reply.body.count)\r\nConnection: close\r\n\r\n"
        let body = reply.sendOnly.map { reply.body.prefix($0) } ?? reply.body[...]
        if reply.slowSliceDelay <= 0 {
            // Send the reply as the final message (FIN, and close_notify under TLS), then wait for the client
            // to hang up before cancelling. A cancel() right after contentProcessed can reset the connection
            // while the tail of the body is still queued, so a "sends 150,000 bytes then closes" reply reached
            // the client as 0..150,000 bytes: a resume then restarted from byte 0 and met the truncating
            // handler again ("network connection lost"). Cancel after a timeout if the client never closes.
            c.send(content: Data(out.utf8) + body, contentContext: .finalMessage, isComplete: true,
                   completion: .contentProcessed { _ in
                       c.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in c.cancel() }
                       self.queue.asyncAfter(deadline: .now() + 5) { c.cancel() }
                   })
            return
        }
        c.send(content: Data(out.utf8), completion: .contentProcessed { _ in })
        let all = Data(body)
        DispatchQueue.global().async {
            var offset = 0
            while offset < all.count {
                let slice = all[offset..<min(offset + 65_536, all.count)]
                let sem = DispatchSemaphore(value: 0)
                c.send(content: Data(slice), completion: .contentProcessed { _ in sem.signal() })
                sem.wait()
                offset += slice.count
                Thread.sleep(forTimeInterval: reply.slowSliceDelay)
            }
            c.cancel()
        }
    }

    // MARK: TLS identity

    private static let identityLock = NSLock()
    private static var cached: SecIdentity?

    static func identity() throws -> SecIdentity {
        try identityLock.withLock {
            if let cached { return cached }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flash-url-test-cert-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            func openssl(_ args: [String]) throws {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try p.run(); p.waitUntilExit()
                if p.terminationStatus != 0 { throw NSError(domain: "openssl", code: Int(p.terminationStatus)) }
            }
            let key = dir.appendingPathComponent("k.pem").path, cert = dir.appendingPathComponent("c.pem").path
            let p12 = dir.appendingPathComponent("i.p12").path
            try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "2", "-subj", "/CN=localhost"])
            try openssl(["pkcs12", "-export", "-inkey", key, "-in", cert, "-out", p12, "-passout", "pass:x"])
            var items: CFArray?
            var importOptions: [String: Any] = [kSecImportExportPassphrase as String: "x"]
            // Keep the throwaway identity out of the keychain where the OS allows it:
            // importing into a locked login keychain (an SSH session) fails with -26276.
            if #available(macOS 15, *) { importOptions[kSecImportToMemoryOnly as String] = true }
            let status = SecPKCS12Import(try Data(contentsOf: URL(fileURLWithPath: p12)) as CFData,
                                         importOptions as CFDictionary, &items)
            guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
                  let identity = first[kSecImportItemIdentity as String] else {
                throw NSError(domain: "SecPKCS12Import", code: Int(status))
            }
            let id = identity as! SecIdentity
            cached = id
            return id
        }
    }
}
