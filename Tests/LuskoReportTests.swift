// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The report sender (Sources/Vorssaint/Lusko/Features/Report). Runs as `./build.sh --test-suite=lusko-report`.
//
// Every expected value below is HARDCODED and was produced by libsodium (libsodium-wrappers 0.7, the pull side's
// library) or by openssl, not by the code under test. The sealed-box vectors use the recipient pair
// sk = 0x01..0x20, and the ephemeral secret 0x41..0x60.

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LuskoReportTests {
    private static let sk = hex("0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20")
    private static let pk = hex("07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c")
    private static let esk = hex("4142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f60")
    private static let message = Data("hello report".utf8)

    static func run(_ suite: TestSuite) {
        suite.run("report seal known answers") { seal(suite) }
        suite.run("report signature") { signature(suite) }
        suite.run("report zip and bundle") { bundle(suite) }
        suite.run("report upload responses") { upload(suite) }
        suite.run("report outbox") { outbox(suite) }
        suite.run("report sender") { sender(suite) }
        suite.run("report config") { configAndFallback(suite) }
        suite.run("report copy-text fallback") { copyFallback(suite) }
        suite.run("report diagnostics") { diagnostics(suite) }
        suite.run("disclaimer") { disclaimer(suite) }
        suite.run("report redaction") { redaction(suite) }
        suite.run("report redaction letterbox") { letterbox(suite) }
        suite.run("report seal opens with libsodium") { libsodiumInterop(suite) }
    }

    private static func hex(_ s: String) -> Data { ReportSignature.bytes(fromHex: s)! }

    /// Runs async code to completion from a synchronous test.
    private final class Box<T>: @unchecked Sendable { var value: T? }
    private static func wait<T>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    // MARK: Sealed box

    private static func seal(_ suite: TestSuite) {
        // libsodium composed the same box from generichash(24) + crypto_box_easy, and crypto_box_seal_open opened it.
        let composed = "64b101b1d0be5a8704bd078f9895001fc03e8e9f9522f188dd128d9846d48466a92eb158b9cf7a6152402357f2cf13e39742643b781d5d591c0c90c5"
        let ours = try? ReportSeal.sealedBox(message, publicKey: pk, ephemeralSecret: esk)
        suite.expect(ours.map(ReportSignature.hex) == composed, "fixed-ephemeral seal differs from libsodium's composition")

        // Real crypto_box_seal output from libsodium (random ephemeral key): we must open it.
        let real = hex("85e494cb5ae0cf3fe8aadcfe730c0a154fee73020dd970866fb7e2d6154d2f4d6ca12c8f9408797b3f879ea040861107c32c146735ca79426e81ada1")
        suite.expect(ReportSeal.openSealedBox(real, publicKey: pk, secretKey: sk) == message, "libsodium's crypto_box_seal does not open")
        let empty = hex("c7f8a80752a9e4fe68b214a25c77424127bd8e4ac29519db579a108d09de2f3679219641b10e3a5186d5f3f4044017ba")
        suite.expect(ReportSeal.openSealedBox(empty, publicKey: pk, secretKey: sk) == Data(), "libsodium's empty seal does not open")
        suite.expect((try? ReportSeal.sealedBox(Data(), publicKey: pk, ephemeralSecret: esk))?.count == 48, "empty message seals to 48 bytes")

        // Random seal round trips, differs every time, has the libsodium length.
        let a = try? ReportSeal.sealedBox(message, publicKey: pk)
        let b = try? ReportSeal.sealedBox(message, publicKey: pk)
        suite.expect(a?.count == 12 + 48, "sealed length \(a?.count ?? -1)")
        suite.expect(a != nil && a != b, "two seals of one message must differ (fresh ephemeral key)")
        suite.expect(a.flatMap { ReportSeal.openSealedBox($0, publicKey: pk, secretKey: sk) } == message, "round trip")

        // A wrong key, a flipped ciphertext byte and a short box do not open.
        var otherSecret = sk
        otherSecret[10] ^= 1 // not byte 0: X25519 clamps its low bits, so flipping bit 0 there is the same key
        suite.expect(a.flatMap { ReportSeal.openSealedBox($0, publicKey: pk, secretKey: otherSecret) } == nil, "wrong key opened")
        var tampered = a!
        tampered[tampered.count - 1] ^= 1
        suite.expect(ReportSeal.openSealedBox(tampered, publicKey: pk, secretKey: sk) == nil, "tampered box opened")
        suite.expect(ReportSeal.openSealedBox(Data(count: 47), publicKey: pk, secretKey: sk) == nil, "short box opened")

        // Envelope framing.
        let env = try? ReportSeal.envelope(zip: message, publicKey: pk, keyID: 7)
        suite.expect(env.map { Array($0.prefix(5)) } == [0x52, 0x50, 0x54, 0x31, 7], "envelope header")
        suite.expect(env?.count == 5 + 12 + 48, "envelope length")
        let opened = env.flatMap { ReportSeal.openEnvelope($0, publicKey: pk, secretKey: sk) }
        suite.expect(opened?.keyID == 7 && opened?.zip == message, "envelope round trip")
        suite.expect(ReportSeal.openEnvelope(Data("XXXX".utf8) + Data([1]) + a!, publicKey: pk, secretKey: sk) == nil, "bad magic opened")
        for bad in [0, 256, -1] {
            suite.expect((try? ReportSeal.envelope(zip: message, publicKey: pk, keyID: bad)) == nil, "key ID \(bad) accepted")
        }
        suite.expect((try? ReportSeal.envelope(zip: message, publicKey: Data(count: 31), keyID: 1)) == nil, "short public key accepted")
    }

    // MARK: Signature

    private static func signature(_ suite: TestSuite) {
        // The CONTRACT known-answer vector (report-intake/reporter/test/crypto.test.ts, computed with openssl).
        let key = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        let body = Data("hello report".utf8)
        suite.expect(ReportSignature.sha256Hex(body) == "6dce0a4409fabc637beaa80f9a1d36e0528575f6201c4834d02f6ec7e421fd66", "sha256 hex")
        let known = "a984d5731ee77a0d801ee71a00215d45caca48d834d9a78796f9a0d2f6522f97"
        suite.expect(ReportSignature.sign(signingKeyHex: key, app: "yarrix", timestamp: 1_700_000_000, body: body) == known, "known-answer signature")
        suite.expect(ReportSignature.sign(signingKeyHex: key, app: "other", timestamp: 1_700_000_000, body: body) != known, "app not in the signature")
        suite.expect(ReportSignature.sign(signingKeyHex: key, app: "yarrix", timestamp: 1_700_000_001, body: body) != known, "timestamp not in the signature")
        suite.expect(ReportSignature.sign(signingKeyHex: key, app: "yarrix", timestamp: 1_700_000_000, body: Data("hello reporT".utf8)) != known, "body not in the signature")
        suite.expect(ReportSignature.sign(signingKeyHex: "ff" + key.dropFirst(2), app: "yarrix", timestamp: 1_700_000_000, body: body) != known, "key not in the signature")
        suite.expect(ReportSignature.sign(signingKeyHex: "not-hex", app: "yarrix", timestamp: 1, body: body) == nil, "non-hex key accepted")
        suite.expect(ReportSignature.sign(signingKeyHex: "abc", app: "yarrix", timestamp: 1, body: body) == nil, "odd-length key accepted")
    }

    // MARK: Zip and bundle

    private static let appInfo = ReportAppInfo(app: "mixer", appVersion: "3.4.1", commit: "abc1234", platform: "macOS 26.1 arm64")
    private static let when = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14T22:13:20Z
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

    private static func bundle(_ suite: TestSuite) {
        suite.expect(ReportZip.crc32(Data("123456789".utf8)) == 0xCBF4_3926, "crc32 check value")
        suite.expect(ReportZip.crc32(Data()) == 0, "crc32 of nothing")

        let entries: [(name: String, data: Data)] = [("a.txt", Data("alpha".utf8)), ("b.bin", Data([0, 1, 2, 255]))]
        let zip = ReportZip.make(entries, modified: when)
        let read = ReportZip.read(zip)
        suite.expect(read?.count == 2 && read?["a.txt"] == Data("alpha".utf8) && read?["b.bin"] == Data([0, 1, 2, 255]), "zip round trip")
        suite.expect(Array(zip.prefix(4)) == [0x50, 0x4B, 0x03, 0x04], "zip starts with a local header")
        // The system unzip is an independent reader of the format.
        suite.expect(systemUnzipListing(zip) == ["a.txt", "b.bin"], "system unzip does not list a.txt, b.bin: \(systemUnzipListing(zip))")

        let sub = ReportSubmission(kind: .bug, category: "Window layout", notes: "It \"broke\"\nline two", email: " me@example.com ", screenshot: png)
        let built = try? ReportBundle.zip(app: appInfo, submission: sub, context: ["macOS": "26.1", "language": "en"], now: when)
        suite.expect(built?.files == ["report.json", "notes.md", "screenshot.png", "context.json"], "files: \(built?.files ?? [])")
        let files = built.flatMap { ReportZip.read($0.zip) }
        suite.expect(files?["screenshot.png"] == png, "screenshot bytes")
        suite.expect(files?["notes.md"] == Data("It \"broke\"\nline two".utf8), "notes bytes")
        let expectedJSON = """
        {
          "schema": "report/2",
          "app": "mixer",
          "appVersion": "3.4.1",
          "commit": "abc1234",
          "kind": "bug",
          "category": "Window layout",
          "createdAt": "2023-11-14T22:13:20.000Z",
          "platform": "macOS 26.1 arm64",
          "email": "me@example.com"
        }
        """
        suite.expect(files?["report.json"].map { String(decoding: $0, as: UTF8.self) } == expectedJSON, "report.json: \(files?["report.json"].map { String(decoding: $0, as: UTF8.self) } ?? "nil")")
        let ctx = files?["context.json"].flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
        suite.expect(ctx == ["macOS": "26.1", "language": "en"], "context.json")

        // No email typed: the key is absent. A feature needs no screenshot. A long category is cut to the 64 the pull side allows.
        let feature = ReportSubmission(kind: .feature, category: String(repeating: "x", count: 90), notes: "", email: "  ", screenshot: nil)
        let f = try? ReportBundle.zip(app: appInfo, submission: feature, context: [:], now: when)
        suite.expect(f?.files == ["report.json", "notes.md"], "feature files: \(f?.files ?? [])")
        let fr = f.flatMap { ReportZip.read($0.zip) }?["report.json"].flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
        suite.expect(fr?["email"] == nil && fr?["category"]?.count == 64 && fr?["kind"] == "feature", "feature manifest \(String(describing: fr))")

        var bug = sub; bug.screenshot = nil
        suite.expect((try? ReportBundle.zip(app: appInfo, submission: bug, context: [:], now: when)) == nil, "a bug without a screenshot was bundled")
        for bad in ["nope", "a@b", "a b@c.de", "@c.de", "a@@c.de", "a@c."] {
            var s = sub; s.email = bad
            suite.expect((try? ReportBundle.zip(app: appInfo, submission: s, context: [:], now: when)) == nil, "email \(bad) accepted")
        }
    }

    private static func systemUnzipListing(_ zip: Data) -> [String] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-report-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? zip.write(to: file)) != nil else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        p.arguments = ["-1", file.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    // MARK: Upload

    /// A scripted server: answers in order, records every request it saw.
    private final class Server: @unchecked Sendable {
        var replies: [(Int, String, [String: String])]
        var seen: [URLRequest] = []
        var bodies: [Data] = []
        var failWith: Error?
        init(_ replies: [(Int, String, [String: String])]) { self.replies = replies }
        var transport: ReportTransport {
            { [self] request, body in
                seen.append(request)
                bodies.append(body)
                if let failWith { throw failWith }
                let (status, json, headers) = replies.isEmpty ? (500, "{}", [:]) : replies.removeFirst()
                let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
                return (Data(json.utf8), http)
            }
        }
    }

    private static let cfg = ReportUploadConfig(
        endpoint: URL(string: "https://reports.example.test/v1/reports")!, app: "yarrix",
        signingKeyHex: "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
    private static let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private static func send(_ replies: [(Int, String, [String: String])], failWith: Error? = nil) -> (ReportSendResult, Server) {
        let server = Server(replies)
        server.failWith = failWith
        let result = wait { await ReportUploader.send(cfg, envelope: Data("hello report".utf8), transport: server.transport, now: { t0 }) }
        return (result, server)
    }

    private static func upload(_ suite: TestSuite) {
        let (ok, server) = send([(201, #"{"id":"mixer-1"}"#, [:])])
        suite.expect(ok == .sent(id: "mixer-1", duplicate: false), "201: \(ok)")
        let req = server.seen.first
        suite.expect(req?.httpMethod == "POST" && req?.url?.absoluteString == "https://reports.example.test/v1/reports", "method and url")
        suite.expect(req?.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream", "content type")
        suite.expect(req?.value(forHTTPHeaderField: "X-Report-App") == "yarrix", "app header")
        suite.expect(req?.value(forHTTPHeaderField: "X-Report-Timestamp") == "1700000000", "timestamp header")
        suite.expect(req?.value(forHTTPHeaderField: "X-Report-Signature") == "a984d5731ee77a0d801ee71a00215d45caca48d834d9a78796f9a0d2f6522f97", "signature header is the known answer")
        suite.expect(server.bodies.first == Data("hello report".utf8), "body")

        suite.expect(send([(200, #"{"id":"mixer-1"}"#, [:])]).0 == .sent(id: "mixer-1", duplicate: true), "200 is a duplicate")
        suite.expect({ if case .retry = send([(201, "{}", [:])]).0 { return true } else { return false } }(), "201 without an id is retried")

        // 401 with the server's clock: retried once, signed with that time.
        let (clock, s2) = send([(401, #"{"error":"unauthorized","serverTime":1700000500}"#, [:]), (201, #"{"id":"mixer-2"}"#, [:])])
        suite.expect(clock == .sent(id: "mixer-2", duplicate: false), "401 retry: \(clock)")
        suite.expect(s2.seen.count == 2 && s2.seen[1].value(forHTTPHeaderField: "X-Report-Timestamp") == "1700000500", "second attempt uses serverTime")
        suite.expect(s2.seen[0].value(forHTTPHeaderField: "X-Report-Signature") != s2.seen[1].value(forHTTPHeaderField: "X-Report-Signature"), "second attempt is re-signed")
        let (twice, s3) = send([(401, #"{"serverTime":1700000500}"#, [:]), (401, #"{"serverTime":1700000500}"#, [:])])
        suite.expect({ if case .rejected(401, .unauthorized, _) = twice { return true } else { return false } }(), "second 401 is final: \(twice)")
        suite.expect(s3.seen.count == 2, "exactly two attempts, got \(s3.seen.count)")
        let (noClock, s4) = send([(401, #"{"error":"unauthorized"}"#, [:])])
        suite.expect({ if case .rejected(401, .unauthorized, _) = noClock { return true } else { return false } }() && s4.seen.count == 1, "401 without serverTime is final")

        suite.expect({ if case .rejected(400, .malformed, _) = send([(400, "{}", [:])]).0 { return true } else { return false } }(), "400")
        suite.expect({ if case .rejected(413, .tooLarge, _) = send([(413, "{}", [:])]).0 { return true } else { return false } }(), "413")
        let limited = send([(429, #"{"error":"rate_limited"}"#, ["Retry-After": "120"])]).0
        suite.expect({ if case .retry(429, 120, _) = limited { return true } else { return false } }(), "429 keeps Retry-After: \(limited)")
        suite.expect({ if case .retry(503, nil, _) = send([(503, "oops", [:])]).0 { return true } else { return false } }(), "5xx retries")
        suite.expect({ if case .retry(nil, nil, _) = send([], failWith: URLError(.notConnectedToInternet)).0 { return true } else { return false } }(), "no network retries")
    }

    // MARK: Outbox

    private final class Clock: @unchecked Sendable { var now: Date; init(_ d: Date) { now = d } }

    private static func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lusko-report-outbox-\(UUID().uuidString)")
    }

    private static func outbox(_ suite: TestSuite) {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = Clock(t0)
        let box = ReportOutbox(directory: dir, now: { clock.now })
        let env = Data("sealed-bytes".utf8)

        let meta = try? box.enqueue(env, lastError: "offline")
        suite.expect(meta?.state == .queued && meta?.attempts == 1 && meta?.bytes == 12, "enqueue meta")
        suite.expect(ReportOutbox(directory: dir, now: { clock.now }).list().count == 1, "queue survives a new instance (it is on disk)")
        suite.expect(ReportOutbox.backoff(attempts: 0) == 30 && ReportOutbox.backoff(attempts: 1) == 60 && ReportOutbox.backoff(attempts: 7) == 3600 && ReportOutbox.backoff(attempts: 50) == 3600, "backoff schedule")

        // Not due yet: nothing is sent.
        let calls = Box<Int>(); calls.value = 0
        let early = wait { await box.flush { _ in calls.value! += 1; return .sent(id: "x", duplicate: false) } }
        suite.expect(calls.value == 0 && early.sent.isEmpty && early.waiting == 1, "a report that is not due was sent")

        // Due, server down: stays, attempts go up, next try is later.
        clock.now = t0.addingTimeInterval(31)
        let down = wait { await box.flush { _ in .retry(status: 503, retryAfter: nil, message: "down") } }
        suite.expect(down.sent.isEmpty && down.waiting == 1, "down flush")
        let after = box.list().first
        suite.expect(after?.attempts == 2 && after?.lastError == "down" && (after?.notBefore ?? 0) == (t0.timeIntervalSince1970 + 31 + 120) * 1000, "backoff applied: \(String(describing: after))")

        // Retry-After wins over the schedule.
        clock.now = t0.addingTimeInterval(200)
        _ = wait { await box.flush { _ in .retry(status: 429, retryAfter: 600, message: "busy") } }
        suite.expect(box.list().first?.notBefore == (t0.timeIntervalSince1970 + 200 + 600) * 1000, "Retry-After honoured")

        // Force sends regardless of the clock, delivers the stored bytes, and clears the files.
        let received = Box<Data>()
        let sent = wait { await box.flush(force: true) { received.value = $0; return .sent(id: "mixer-9", duplicate: false) } }
        suite.expect(sent.sent == ["mixer-9"] && sent.waiting == 0 && received.value == env, "forced flush delivers: \(sent)")
        suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? ["x"]).isEmpty, "files left behind after a send")

        // A 400/413 drops it (it can never succeed); a refused credential keeps it but out of automatic flushes.
        _ = try? box.enqueue(env)
        let dropped = wait { await box.flush(force: true) { _ in .rejected(status: 400, reason: .malformed, message: "bad") } }
        suite.expect(dropped.dropped.count == 1 && box.list().isEmpty, "400 dropped")
        _ = try? box.enqueue(env)
        _ = wait { await box.flush(force: true) { _ in .rejected(status: 401, reason: .unauthorized, message: "creds") } }
        suite.expect(box.list().first?.state == .rejected, "401 held back")
        let again = Box<Int>(); again.value = 0
        _ = wait { await box.flush(force: true) { _ in again.value! += 1; return .sent(id: "x", duplicate: false) } }
        suite.expect(again.value == 0 && box.list().count == 1, "a held-back report was auto-sent")
        box.discard(box.list()[0].id)

        // A stop at the first retryable failure: later reports are not tried.
        _ = try? box.enqueue(Data("one".utf8)); clock.now = t0.addingTimeInterval(1000)
        _ = try? box.enqueue(Data("two".utf8)); clock.now = t0.addingTimeInterval(2000)
        let attempts = Box<Int>(); attempts.value = 0
        _ = wait { await box.flush(force: true) { _ in attempts.value! += 1; return .retry(status: nil, retryAfter: nil, message: "offline") } }
        suite.expect(attempts.value == 1, "flush hammered a down host: \(attempts.value ?? -1) attempts")
        for m in box.list() { box.discard(m.id) }

        // Ten at most.
        for i in 0..<ReportOutbox.maxQueued { _ = try? box.enqueue(Data("r\(i)".utf8)); clock.now = clock.now.addingTimeInterval(1) }
        suite.expect({ do { try box.enqueue(env); return false } catch { return (error as? ReportOutboxError) == .full } }(), "an eleventh report was queued")
        suite.expect(box.list().count == 10, "queue length")
        suite.expect((try? FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) == 0o700, "outbox directory mode")
    }

    // MARK: Sender

    private static func sender(_ suite: TestSuite) {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = ReportConfig(endpoint: URL(string: "https://reports.example.test/v1/reports")!, app: "mixer", keyID: 1, publicKey: pk,
                                  signingKeyHex: "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
        let clock = Clock(t0)
        let sub = ReportSubmission(kind: .bug, category: "Other", notes: "it broke", email: "", screenshot: png)

        // Offline: queued, on disk, still ciphertext only.
        let offline = Server([]); offline.failWith = URLError(.notConnectedToInternet)
        let sender = ReportSender(config: config, outbox: ReportOutbox(directory: dir, now: { clock.now }), transport: offline.transport, now: { clock.now })
        let first = wait { await sender.submit(app: appInfo, submission: sub, context: ["macOS": "26.1"]) }
        suite.expect({ if case .queued = first { return true } else { return false } }(), "offline submit: \(first)")
        let stored = (try? FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".bin") }) ?? []
        let blob = stored.first.flatMap { try? Data(contentsOf: dir.appendingPathComponent($0)) }
        suite.expect(blob != nil && blob!.prefix(4) == Data("RPT1".utf8) && blob!.range(of: Data("it broke".utf8)) == nil, "queued file is a sealed envelope, not plaintext")

        // Back online: the queued report goes out, signed now, and opens to the bundle.
        clock.now = t0.addingTimeInterval(3600)
        let online = Server([(201, #"{"id":"mixer-7"}"#, [:])])
        let sender2 = ReportSender(config: config, outbox: ReportOutbox(directory: dir, now: { clock.now }), transport: online.transport, now: { clock.now })
        let flushed = wait { await sender2.flush() }
        suite.expect(flushed.sent == ["mixer-7"] && flushed.waiting == 0, "flush: \(flushed)")
        suite.expect(online.seen.first?.value(forHTTPHeaderField: "X-Report-Timestamp") == String(Int(t0.timeIntervalSince1970) + 3600), "queued report is signed at send time")
        suite.expect(online.seen.first?.value(forHTTPHeaderField: "X-Report-App") == "mixer", "app header")
        let opened = online.bodies.first.flatMap { ReportSeal.openEnvelope($0, publicKey: pk, secretKey: sk) }
        let files = opened.flatMap { ReportZip.read($0.zip) }
        suite.expect(opened?.keyID == 1 && files?["notes.md"] == Data("it broke".utf8) && files?["screenshot.png"] == png, "envelope opens to the bundle")

        // Online straight away.
        let live = Server([(201, #"{"id":"mixer-8"}"#, [:])])
        let direct = ReportSender(config: config, outbox: ReportOutbox(directory: tempDirectory(), now: { clock.now }), transport: live.transport, now: { clock.now })
        let sentNow = wait { await direct.submit(app: appInfo, submission: sub, context: [:]) }
        suite.expect(sentNow == .sent(id: "mixer-8", duplicate: false), "direct submit: \(sentNow)")

        // Server refusals.
        func outcome(_ status: Int, _ body: String) -> ReportSubmitOutcome {
            let s = Server([(status, body, [:])])
            let d = tempDirectory()
            defer { try? FileManager.default.removeItem(at: d) }
            return wait { await ReportSender(config: config, outbox: ReportOutbox(directory: d), transport: s.transport, now: { clock.now }).submit(app: appInfo, submission: sub, context: [:]) }
        }
        suite.expect({ if case .rejected = outcome(413, "{}") { return true } else { return false } }(), "413 outcome")
        suite.expect({ if case .heldBack = outcome(401, "{}") { return true } else { return false } }(), "401 outcome")
        suite.expect({ if case .queued = outcome(429, "{}") { return true } else { return false } }(), "429 outcome")
        let noShot = ReportSubmission(kind: .bug, category: sub.category, notes: sub.notes, email: "", screenshot: nil)
        let invalid = wait { await direct.submit(app: appInfo, submission: noShot, context: [:]) }
        suite.expect(invalid == .invalid(.screenshotRequired), "bug without screenshot: \(invalid)")
    }

    // MARK: Config

    private static let goodKey = String(repeating: "AB", count: 32)
    private static let goodPK = "wqLF/ayKQi1IjF0DehA72zGNzvCT+eJvi8WDZiwzdy8="
    private static let goodEndpoint = "https://reports.example.test/v1/reports"

    private static func configAndFallback(_ suite: TestSuite) {
        func make(key: String? = goodKey, endpoint: String? = goodEndpoint, pk: String? = goodPK, id: Int? = 1) -> ReportConfig? {
            ReportConfig.make(signingKeyHex: key, endpoint: endpoint, publicKeyBase64: pk, keyID: id)
        }
        suite.expect(make(key: nil) == nil, "a source build (no signing key) must not be configured")
        suite.expect(make(key: "") == nil && make(key: "zz") == nil, "invalid keys")
        suite.expect(make(key: String(repeating: "a", count: 63)) == nil, "short key")
        suite.expect(make(key: String(repeating: "g", count: 64)) == nil, "non-hex 64")
        suite.expect(make(endpoint: nil) == nil && make(endpoint: "") == nil, "no endpoint, no reporting: none is baked into source")
        suite.expect(make(endpoint: "http://reports.example.test/v1/reports") == nil, "an endpoint must be https")
        suite.expect(make(pk: nil) == nil && make(pk: "AAAA") == nil, "a missing or short public key is not configured")
        suite.expect(make(id: nil) == nil, "a missing key ID is not configured")
        let c = make(key: " " + goodKey + "\n", endpoint: " " + goodEndpoint + " ")
        suite.expect(c?.app == "mixer" && c?.keyID == 1 && c?.endpoint.absoluteString == goodEndpoint, "settings come from the arguments")
        suite.expect(c?.publicKey == hex("c2a2c5fdac8a422d488c5d037a103bdb318dcef093f9e26f8bc583662c33772f"), "public key decoded")
        suite.expect(c?.signingKeyHex == String(repeating: "ab", count: 32), "key normalised")
        // Nothing is a source constant: a bundle without the Info.plist keys is not configured.
        suite.expect(ReportConfig.current(bundle: Bundle(for: Box<Int>.self)) == nil, "a bundle without the Info.plist keys is not configured")
        let body = LuskoReportStrings.unavailableBody
        suite.expect(!body.contains("GitHub") && !body.contains("issue"), "no GitHub-issue route is offered")
        suite.expect(body.contains("Copy report text"), "an unconfigured build points at the copy-text route")
    }

    // MARK: copy-text fallback (an unconfigured build)

    private static func copyFallback(_ suite: TestSuite) {
        // A bundle with no intake settings resolves to copy-text: no sender is built, so nothing can be attempted.
        let route = ReportRoute.current(bundle: Bundle(for: Box<Int>.self))
        suite.expect(route == .copyText, "no Info.plist settings: copy text, not upload")
        let configured = ReportConfig.make(signingKeyHex: goodKey, endpoint: goodEndpoint, publicKeyBase64: goodPK, keyID: 1)
        suite.expect(ReportRoute.resolve(config: configured) == .upload(configured!), "with every setting: upload")
        suite.expect(ReportRoute.resolve(config: nil) == .copyText, "nil config: copy text")

        let text = ReportFallback.text(app: appInfo, kind: .bug, category: "Menu bar", notes: "  it crashed  ")
        suite.expect(text == "Bug: Menu bar\n\nit crashed\n\nApp: Lusko 3.4.1 (abc1234)\nPlatform: macOS 26.1 arm64", "text: \(text)")
        suite.expect(ReportConfig.appName == "mixer" && appInfo.app == "mixer", "the routing id stays mixer while the text says Lusko")
        suite.expect(!text.contains("@") && !text.lowercased().contains("email") && !text.contains("http"), "no email, no link in the text")
        suite.expect(ReportFallback.text(app: appInfo, kind: .feature, category: "Other", notes: "").hasPrefix("Feature request: Other\n\n(no notes)"), "feature, empty notes")
        let withErrors = ReportFallback.text(app: appInfo, kind: .bug, category: "Other", notes: "x", recentErrors: "2026-11-25T10:00:00Z [a] boom")
        suite.expect(withErrors.hasSuffix("\n\nRecent errors:\n2026-11-25T10:00:00Z [a] boom"), "ticked errors are in the copied text")
        suite.expect(!ReportFallback.text(app: appInfo, kind: .bug, category: "Other", notes: "x", recentErrors: "").contains("Recent errors"), "no errors, no heading")
    }

    // MARK: disclaimer

    private static func disclaimer(_ suite: TestSuite) {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("docs/DISCLAIMER.md")
        let published = (try? String(contentsOf: url, encoding: .utf8)) ?? "(missing \(url.path))"
        suite.expect(published == LuskoDisclaimer.markdown, "docs/DISCLAIMER.md matches the in-app text")
        let text = LuskoDisclaimer.markdown
        suite.expect(text.contains("no warranty and no support") && text.contains("Limitation of liability"), "the template's terms are present")
        suite.expect(!text.contains("Hosted service") && !text.lowercased().contains("encrypted"), "no hosted-service section, no encryption claim")
        suite.expect(text.contains("Filer note sync") && text.contains("off by default"), "sync described as it is")
    }

    // MARK: diagnostics

    private static func diagnostics(_ suite: TestSuite) {
        let home = "/Users/someone"
        let one = ReportDiagnostics.Entry(date: Date(timeIntervalSince1970: 1_700_000_000), category: "config",
                                          message: "cannot read /Users/someone/Library/x.json for me@example.com\nsecond line")
        let line = ReportDiagnostics.format([one], home: home)
        suite.expect(line == "2023-11-14T22:13:20Z [config] cannot read ~/Library/x.json for <email> second line", "scrubbed single line: \(line)")
        suite.expect(ReportDiagnostics.scrub("/Users/other/a", home: home) == "/Users/~/a", "another user's home is hidden too")
        suite.expect(ReportDiagnostics.format([], home: home).isEmpty, "none: empty")

        let many = (0..<30).map { ReportDiagnostics.Entry(date: Date(timeIntervalSince1970: 1_700_000_000 + Double($0)), category: "c", message: "m\($0)") }
        let lines = ReportDiagnostics.format(many.reversed(), home: home).split(separator: "\n").map(String.init)
        suite.expect(lines.count == 20 && lines.first?.hasSuffix("m10") == true && lines.last?.hasSuffix("m29") == true, "last 20, oldest first: \(lines.count)")
        let long = ReportDiagnostics.format([ReportDiagnostics.Entry(date: .distantPast, category: "c", message: String(repeating: "a", count: 900))], home: home)
        suite.expect(long.count == 300, "a line is cut at 300 characters")

        let base = ["macOS": "26.1"]
        suite.expect(ReportDiagnostics.context(base: base, errors: line, attach: true)["recentErrors"] == line, "ticked: in context")
        suite.expect(ReportDiagnostics.context(base: base, errors: line, attach: false) == base, "unticked: nothing added")
        suite.expect(ReportDiagnostics.context(base: base, errors: "", attach: true) == base, "no errors: nothing added")
        // End to end: the attachment is inside the sealed bundle's context.json and nowhere else.
        let ctx = ReportDiagnostics.context(base: base, errors: line, attach: true)
        let sub = ReportSubmission(kind: .bug, category: "Other", notes: "n", email: "", screenshot: png)
        let zip = try? ReportBundle.zip(app: appInfo, submission: sub, context: ctx, now: t0).zip
        let files = zip.flatMap { ReportZip.read($0) }
        let json = files?["context.json"].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        suite.expect(json?["recentErrors"] == line && files?["notes.md"] == Data("n".utf8), "context.json carries the errors")
    }

    // MARK: redaction

    private static func solidPNG(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// RGB of the pixel at (x, y), y from the top; also the image size and whether it has an alpha channel.
    private static func pixel(_ png: Data, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, w: Int, h: Int, alpha: Bool)? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        let a = img.alphaInfo
        return (Int(px[0]), Int(px[1]), Int(px[2]), img.width, img.height, !(a == .none || a == .noneSkipLast || a == .noneSkipFirst))
    }

    /// Colour management shifts the fixture's red a little on read-back (200,30,30 reads as about 212,51,39); this is "still the red, not black".
    private static func isRed(_ p: (r: Int, g: Int, b: Int, w: Int, h: Int, alpha: Bool)?) -> Bool {
        guard let p else { return false }
        return p.r > 180 && p.g > 20 && p.g < 80 && p.b > 20 && p.b < 70
    }

    private static func redaction(_ suite: TestSuite) {
        let src = solidPNG(width: 100, height: 50, r: 200, g: 30, b: 30)
        let before = pixel(src, 10, 10)
        suite.expect(isRed(before), "fixture is red: \(String(describing: before))")

        suite.expect(ReportRedaction.burn(src, rects: []) == src, "no rectangles: the same bytes")
        suite.expect(ReportRedaction.burn(Data("not an image".utf8), rects: [CGRect(x: 0, y: 0, width: 1, height: 1)]) == nil, "non-image is nil")

        // Box covering x 20..60 (0.2..0.6) and y 10..30 from the TOP (0.2..0.6).
        let one = ReportRedaction.burn(src, rects: [CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)])
        let inside = one.flatMap { pixel($0, 30, 15) }, edgeIn = one.flatMap { pixel($0, 59, 29) }
        suite.expect(inside?.r == 0 && inside?.g == 0 && inside?.b == 0, "inside is black: \(String(describing: inside))")
        suite.expect(edgeIn?.r == 0 && edgeIn?.g == 0 && edgeIn?.b == 0, "last pixel inside is black")
        for (x, y) in [(10, 15), (30, 5), (61, 15), (30, 31), (99, 49), (0, 0)] {
            let p = one.flatMap { pixel($0, x, y) }
            suite.expect(isRed(p), "outside (\(x),\(y)) unchanged: \(String(describing: p))")
        }
        suite.expect(inside?.w == 100 && inside?.h == 50, "size kept")
        suite.expect(inside?.alpha == false, "no alpha channel after burning")
        suite.expect(one != src, "bytes changed")

        // Two boxes, one running off the image: clamped, the first still there.
        let two = ReportRedaction.burn(src, rects: [CGRect(x: 0, y: 0, width: 0.1, height: 0.2), CGRect(x: 0.9, y: 0.8, width: 0.5, height: 0.5)])
        let tl = two.flatMap { pixel($0, 2, 2) }, br = two.flatMap { pixel($0, 99, 49) }, mid = two.flatMap { pixel($0, 50, 25) }
        suite.expect(tl?.r == 0 && br?.r == 0 && isRed(mid) && two.flatMap { pixel($0, 0, 0) }?.w == 100, "two boxes, clamped: tl \(String(describing: tl)) br \(String(describing: br))")

        // rect(from:to:in:)
        let r = ReportRedaction.rect(from: CGPoint(x: 150, y: 20), to: CGPoint(x: 50, y: -30), container: CGSize(width: 100, height: 50), imagePixels: CGSize(width: 200, height: 100))
        suite.expect(r == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.4), "dragged box is clamped to the image and normalised: \(String(describing: r))")
        suite.expect(ReportRedaction.rect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 12, y: 40), container: CGSize(width: 100, height: 50), imagePixels: CGSize(width: 200, height: 100)) == nil, "a sliver is not a box")
        suite.expect(ReportRedaction.rect(from: .zero, to: CGPoint(x: 10, y: 10), container: .zero, imagePixels: CGSize(width: 200, height: 100)) == nil, "no size, no box")
    }

    private typealias Px = (r: Int, g: Int, b: Int, w: Int, h: Int, alpha: Bool)
    private static func near(_ a: CGRect?, _ b: CGRect) -> Bool {
        guard let a else { return false }
        return abs(a.minX - b.minX) < 1e-9 && abs(a.minY - b.minY) < 1e-9 && abs(a.width - b.width) < 1e-9 && abs(a.height - b.height) < 1e-9
    }
    private static func isBlack(_ p: Px?) -> Bool { p?.r == 0 && p?.g == 0 && p?.b == 0 }

    private static func letterbox(_ suite: TestSuite) {
        let wideSize = CGSize(width: 200, height: 100), tallSize = CGSize(width: 100, height: 200)
        // Wide image 200x100 shown in a 100x100 overlay: drawn at y 25..75, bars above and below.
        let wide = solidPNG(width: 200, height: 100, r: 200, g: 30, b: 30)
        let container = CGSize(width: 100, height: 100)
        suite.expect(ReportRedaction.pixelSize(wide) == wideSize, "pixel size read")
        suite.expect(ReportRedaction.displayedRect(imagePixels: wideSize, in: container) == CGRect(x: 0, y: 25, width: 100, height: 50), "wide image displayed rect")
        // Drag (20,40)-(60,60) on the overlay is image pixels x 40..120, y 30..70.
        let box = ReportRedaction.rect(from: CGPoint(x: 20, y: 40), to: CGPoint(x: 60, y: 60), container: container, imagePixels: wideSize)
        suite.expect(near(box, CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.4)), "wide: fractions are of the image, not the overlay: \(String(describing: box))")
        let out = box.flatMap { ReportRedaction.burn(wide, rects: [$0]) }
        for (x, y) in [(40, 30), (119, 69), (80, 50)] { suite.expect(isBlack(out.flatMap { pixel($0, x, y) }), "wide: (\(x),\(y)) under the drawn box is black") }
        for (x, y) in [(39, 50), (120, 50), (80, 29), (80, 70), (0, 0), (199, 99)] { suite.expect(isRed(out.flatMap { pixel($0, x, y) }), "wide: (\(x),\(y)) outside the box is untouched") }

        // Tall image 100x200 in a 100x100 overlay: drawn at x 25..75.
        let tall = solidPNG(width: 100, height: 200, r: 200, g: 30, b: 30)
        suite.expect(ReportRedaction.displayedRect(imagePixels: tallSize, in: container) == CGRect(x: 25, y: 0, width: 50, height: 100), "tall image displayed rect")
        // Drag (40,10)-(60,50) is image pixels x 30..70, y 20..100.
        let tb = ReportRedaction.rect(from: CGPoint(x: 40, y: 10), to: CGPoint(x: 60, y: 50), container: container, imagePixels: tallSize)
        suite.expect(near(tb, CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.4)), "tall: fractions of the image: \(String(describing: tb))")
        let tout = tb.flatMap { ReportRedaction.burn(tall, rects: [$0]) }
        for (x, y) in [(30, 20), (69, 99), (50, 60)] { suite.expect(isBlack(tout.flatMap { pixel($0, x, y) }), "tall: (\(x),\(y)) under the drawn box is black") }
        for (x, y) in [(29, 60), (70, 60), (50, 19), (50, 100), (0, 0), (99, 199)] { suite.expect(isRed(tout.flatMap { pixel($0, x, y) }), "tall: (\(x),\(y)) outside the box is untouched") }

        // A drag that runs into a bar is clamped to the image edge; one wholly in a bar is discarded.
        let clamped = ReportRedaction.rect(from: CGPoint(x: 50, y: 10), to: CGPoint(x: 100, y: 50), container: container, imagePixels: wideSize)
        suite.expect(near(clamped, CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)), "drag into the top bar is clamped to the image: \(String(describing: clamped))")
        suite.expect(ReportRedaction.rect(from: CGPoint(x: 10, y: 2), to: CGPoint(x: 90, y: 20), container: container, imagePixels: wideSize) == nil, "drag wholly in the bar is discarded")
        suite.expect(ReportRedaction.rect(from: CGPoint(x: 5, y: 10), to: CGPoint(x: 20, y: 90), container: container, imagePixels: tallSize) == nil, "drag wholly in the side bar is discarded")
        suite.expect(ReportRedaction.rect(from: .zero, to: CGPoint(x: 10, y: 10), container: .zero, imagePixels: wideSize) == nil, "no container, no box")
        suite.expect(ReportRedaction.rect(from: .zero, to: CGPoint(x: 10, y: 10), container: container, imagePixels: .zero) == nil, "no image size, no box")
    }

    // MARK: libsodium

    /// Seals with our code and opens with libsodium itself (the library the pull job uses), through bun.
    private static func libsodiumInterop(_ suite: TestSuite) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let intake = ProcessInfo.processInfo.environment["REPORT_INTAKE_DIR"] ?? "\(home)/report-intake"
        let lib = "\(intake)/reporter/node_modules/libsodium-wrappers"
        let bun = ["\(home)/.bun/bin/bun", "/opt/homebrew/bin/bun", "/usr/local/bin/bun"].first { FileManager.default.isExecutableFile(atPath: $0) }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/report-seal-open.ts").path
        guard let bun, FileManager.default.fileExists(atPath: lib) else {
            print("  SKIPPED live libsodium check: needs bun and \(lib) (set REPORT_INTAKE_DIR)")
            suite.expect(true, "libsodium interop skipped: bun or libsodium-wrappers not found")
            return
        }
        let sub = ReportSubmission(kind: .bug, category: "Other", notes: "interop notes", email: "me@example.com", screenshot: png + Data((0..<5000).map { UInt8($0 % 251) }))
        guard let built = try? ReportBundle.zip(app: appInfo, submission: sub, context: ["k": "v"], now: when),
              let envelope = try? ReportSeal.envelope(zip: built.zip, publicKey: pk, keyID: 1) else {
            suite.expect(false, "could not build the interop envelope"); return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-report-\(UUID().uuidString).rpt")
        defer { try? FileManager.default.removeItem(at: file) }
        try? envelope.write(to: file)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [script, lib, file.path, ReportSignature.hex(pk), ReportSignature.hex(sk)]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        guard (try? p.run()) != nil else { suite.expect(false, "could not start bun"); return }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        suite.expect(p.terminationStatus == 0 && json != nil, "libsodium could not open our envelope: \(errText)")
        suite.expect(json?["magic"] as? String == "RPT1" && json?["keyId"] as? Int == 1, "envelope header as read by libsodium")
        let files = json?["files"] as? [String: String]
        suite.expect(files?["notes.md"] == ReportSignature.hex(Data("interop notes".utf8)), "notes.md as opened by libsodium")
        suite.expect(files?["screenshot.png"] == ReportSignature.hex(sub.screenshot!), "screenshot.png as opened by libsodium")
        suite.expect(Set(files?.keys.map { $0 } ?? []) == ["report.json", "notes.md", "screenshot.png", "context.json"], "zip entries as read by libsodium's side")
    }
}
