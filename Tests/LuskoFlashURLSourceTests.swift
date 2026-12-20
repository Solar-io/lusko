// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.4: the URL source against real loopback HTTP and HTTPS servers (Tests/LuskoFlashURLTestServer.swift).
// Mutations B14-B16 (Tests/LuskoFlashURLMutations.sh) must turn the NAMED cases red.

import CryptoKit
import Foundation

enum LuskoFlashURLSourceTests {
    static let password = "Zx9-correct-horse-battery"
    static let username = "alice-the-tester"

    static func sha(_ data: Data) -> String { FlashEngine.hex(SHA256.hash(data: data)) }

    static func body(_ n: Int, seed: UInt8 = 7) -> Data {
        var d = Data(count: n)
        var x = UInt32(seed) &+ 12_345
        for i in 0..<n { x = x &* 1_664_525 &+ 1_013_904_223; d[i] = UInt8(truncatingIfNeeded: x >> 24) }
        return d
    }

    static func basic(_ user: String = username, _ pass: String = password) -> String {
        "Basic " + Data("\(user):\(pass)".utf8).base64EncodedString()
    }

    static func options(allowHTTP: Bool = false, log: FlashLogStore? = nil, tempRoot: URL? = nil) -> FlashURLOptions {
        var o = FlashURLOptions()
        o.allowHTTP = allowHTTP
        o.log = log
        o.idleTimeout = 10
        o.trustOverride = { _ in true }   // loopback self-signed certificate
        o.freeSpace = { _ in UInt64.max / 2 }
        if let tempRoot { o.tempRoot = tempRoot }
        return o
    }

    static func target(_ url: String, user: String? = nil, pass: String? = nil, allowHTTP: Bool = false) -> FlashURLTarget {
        switch FlashURLSource.parse(url, username: user, password: pass, allowHTTP: allowHTTP) {
        case .success(let t): return t
        case .failure(let e): fatalError("test URL \(url) did not parse: \(e)")
        }
    }

    /// Runs a job, returning the result or the error; always cleans up.
    static func download(_ t: FlashURLTarget, _ o: FlashURLOptions, cancel: @escaping () -> Bool = { false },
                         progress: @escaping (UInt64, UInt64?) -> Void = { _, _ in }) -> (FlashURLResult?, FlashURLError?, FlashURLJob) {
        let job = FlashURLJob(target: t, options: o)
        do { return (try job.run(cancel: cancel, progress: progress), nil, job) }
        catch let e as FlashURLError { return (nil, e, job) }
        catch { return (nil, .network("\(error)"), job) }
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }
        let isolatedTemp = FileManager.default.temporaryDirectory.appendingPathComponent("flash-url-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: isolatedTemp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedTemp) }

        named("URLSource.testEnterAValidURL") {
            for bad in ["", "   ", "example.com/img.iso", "localhost:8080/x", "https://", "https:///x", "not a url", "file:///etc/passwd"] {
                suite.expect(FlashURLSource.parse(bad) == .failure(.enterValidURL), "\(bad.debugDescription) -> \(FlashURLSource.parse(bad))")
            }
            suite.expect(FlashURLError.enterValidURL.message == "Enter a valid URL.", "wording: \(FlashURLError.enterValidURL.message)")
        }

        named("URLSource.testUnsupportedProtocol") {
            for scheme in ["ftp", "sftp", "smb", "ws"] {
                let r = FlashURLSource.parse("\(scheme)://host.example/a.img")
                suite.expect(r == .failure(.unsupportedProtocol(scheme)), "\(scheme) -> \(r)")
            }
            suite.expect(FlashURLError.unsupportedProtocol("ftp").message.hasPrefix("Unsupported protocol ftp://"),
                         "wording: \(FlashURLError.unsupportedProtocol("ftp").message)")
        }

        named("URLSource.testHttpRefused") {  // B15
            suite.expect(FlashURLSource.parse("http://host.example/a.img") == .failure(.httpNotAllowed),
                         "http by default: \(FlashURLSource.parse("http://host.example/a.img"))")
            suite.expect(FlashURLSource.parse("HTTP://host.example/a.img", allowHTTP: false) == .failure(.httpNotAllowed), "case-insensitive scheme")
            if case .success(let t) = FlashURLSource.parse("http://host.example/a.img", allowHTTP: true) {
                suite.expect(t.url.absoluteString == "http://host.example/a.img", "override keeps the URL")
            } else { suite.expect(false, "the explicit override must allow http") }
            suite.expect(FlashURLSource.parse("https://host.example/a.img") != .failure(.httpNotAllowed), "https is fine")
        }

        named("URLSource.testNoCredsOverHttp") {  // B15
            suite.expect(FlashURLSource.parse("http://host.example/a", username: "u", password: "p", allowHTTP: true) == .failure(.credentialsOverHTTP),
                         "fields over http: \(FlashURLSource.parse("http://host.example/a", username: "u", password: "p", allowHTTP: true))")
            suite.expect(FlashURLSource.parse("http://u:p@host.example/a", allowHTTP: true) == .failure(.credentialsOverHTTP), "userinfo over http")
            suite.expect(FlashURLSource.parse("http://u@host.example/a", allowHTTP: true) == .failure(.credentialsOverHTTP), "username-only over http")
            suite.expect(FlashURLSource.parse("http://u:p@host.example/a", allowHTTP: false) != .success(FlashURLTarget(url: URL(string: "http://host.example/a")!, username: "u", password: "p", notes: [])),
                         "never succeeds")
        }

        named("URLSource.testUserinfoAndFragmentAreMovedOut") {
            guard case .success(let t) = FlashURLSource.parse("https://bob%40corp:s%2Fecret@host.example/dir/a.img.xz?x=1#top") else {
                suite.expect(false, "should parse"); return
            }
            suite.expect(t.url.absoluteString == "https://host.example/dir/a.img.xz?x=1", "url: \(t.url.absoluteString)")
            suite.expect(t.username == "bob@corp" && t.password == "s/ecret", "creds: \(t.username ?? "nil") / \(t.password ?? "nil")")
            suite.expect(t.notes.contains(.fragmentRemoved) && t.notes.contains(.credentialsMovedFromURL), "notes: \(t.notes)")
            suite.expect(FlashURLNote.fragmentRemoved.message == "Everything after # in an address is never sent to the server, so it was removed.",
                         "fragment note wording")
            guard case .success(let both) = FlashURLSource.parse("https://u1:p1@host.example/a", username: "u2", password: "p2") else {
                suite.expect(false, "should parse"); return
            }
            suite.expect(both.username == "u2" && both.password == "p2", "explicit fields win over the URL's")
            suite.expect(!"\(t)".contains("s/ecret") && !"\(both)".contains("p2"), "description must not print the password: \(t)")
        }

        named("URLSource.testLocalNameAndContentRange") {
            suite.expect(FlashURLSource.localName(candidates: ["/x/pi.IMG.XZ"], contentDisposition: nil) == "download.xz", "xz")
            suite.expect(FlashURLSource.localName(candidates: ["/get", "/final/disk.iso"], contentDisposition: nil) == "download.iso", "final URL")
            suite.expect(FlashURLSource.localName(candidates: ["/get"], contentDisposition: "attachment; filename=\"os.zip\"") == "download.zip", "disposition")
            suite.expect(FlashURLSource.localName(candidates: ["/get"], contentDisposition: nil) == "download", "unknown stays bare")
            let r = FlashURLTransfer.parseContentRange("bytes 100-199/200")
            suite.expect(r?.start == 100 && r?.total == 200, "range parse")
            suite.expect(FlashURLTransfer.parseContentRange("bytes 5-9/*")?.total == nil, "unknown total")
            suite.expect(FlashURLTransfer.parseContentRange("items 1-2/3") == nil, "wrong unit")
        }

        named("URLSource.testHttpsDownloadKnowsSizeAndHashBeforeAnyErase") {
            let data = body(3 * 1_048_576 + 17)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in LoopbackServer.Reply(body: data) }
            var last: UInt64 = 0
            var monotonic = true
            var sawTotal = false
            let (result, error, job) = download(target(server.url("/pi.img")), options(tempRoot: isolatedTemp), progress: { got, total in
                if got < last { monotonic = false }
                last = got
                if total == UInt64(data.count) { sawTotal = true }
            })
            defer { job.cleanup() }
            suite.expect(error == nil, "error: \(String(describing: error))")
            suite.expect(result?.bytes == UInt64(data.count), "bytes \(String(describing: result?.bytes))")
            suite.expect(result?.sha256 == sha(data), "sha \(String(describing: result?.sha256)) vs \(sha(data))")
            suite.expect(result?.fileName == "download.img", "name \(String(describing: result?.fileName))")
            suite.expect(monotonic && last == UInt64(data.count) && sawTotal, "progress ended at \(last), monotonic \(monotonic), total seen \(sawTotal)")
            if let path = result?.path {
                let onDisk = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
                suite.expect(sha(onDisk) == sha(data), "file content equals the served bytes")
                let attrs = try? FileManager.default.attributesOfItem(atPath: path)
                suite.expect((attrs?[.posixPermissions] as? Int) == 0o600, "file mode \(String(describing: attrs?[.posixPermissions]))")
                let dirAttrs = try? FileManager.default.attributesOfItem(atPath: (path as NSString).deletingLastPathComponent)
                suite.expect((dirAttrs?[.posixPermissions] as? Int) == 0o700, "dir mode \(String(describing: dirAttrs?[.posixPermissions]))")
            }
            suite.expect(server.requests.first?.headers["accept-encoding"] == "identity", "asks for the raw bytes")
            suite.expect(server.requests.first?.headers["authorization"] == nil, "no credentials were offered unasked")
        }

        named("URLSource.testPlainHttpWorksOnlyWithTheOverride") {
            let data = body(10_000)
            guard let server = LoopbackServer.make(tls: false, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in LoopbackServer.Reply(body: data) }
            let (result, error, job) = download(target(server.url("/a.bin"), allowHTTP: true), options(allowHTTP: true, tempRoot: isolatedTemp))
            defer { job.cleanup() }
            suite.expect(error == nil && result?.sha256 == sha(data), "override download: \(String(describing: error))")
        }

        named("URLSource.testBasicAuthAnsweredOnlyOnChallenge") {
            let data = body(50_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { req in
                req.headers["authorization"] == basic()
                    ? LoopbackServer.Reply(body: data)
                    : LoopbackServer.Reply(status: 401, headers: [("WWW-Authenticate", "Basic realm=\"images\"")])
            }
            let (ok, err, job) = download(target(server.url("/secure.img"), user: username, pass: password), options(tempRoot: isolatedTemp))
            defer { job.cleanup() }
            suite.expect(err == nil && ok?.sha256 == sha(data), "authenticated download failed: \(String(describing: err))")
            suite.expect(server.requests.first?.headers["authorization"] == nil, "first request is anonymous (answered only on challenge)")
            suite.expect(server.requests.contains { $0.headers["authorization"] == basic() }, "the challenge was answered")

            let (_, wrong, j2) = download(target(server.url("/secure.img"), user: username, pass: "wrong"), options(tempRoot: isolatedTemp))
            suite.expect(wrong == .authRejected, "wrong password -> \(String(describing: wrong))")
            suite.expect(j2.directory == nil, "a failed download leaves no temp directory")

            let (_, none, j3) = download(target(server.url("/secure.img")), options(tempRoot: isolatedTemp))
            suite.expect(none == .authRequired, "no credentials -> \(String(describing: none))")
            suite.expect(j3.directory == nil, "no leftovers")
            suite.expect(FlashURLError.authRequired.message == "This address needs a username and password.", "wording")
        }

        named("URLSource.testCrossHostNoAuth") {  // B16
            let data = body(1_000)
            guard let origin = LoopbackServer.make(tls: true, suite), let other = LoopbackServer.make(tls: true, suite) else { return }
            defer { origin.stop(); other.stop() }
            other.handler = { req in
                req.headers["authorization"] != nil
                    ? LoopbackServer.Reply(body: data)
                    : LoopbackServer.Reply(status: 401, headers: [("WWW-Authenticate", "Basic realm=\"other\"")])
            }
            // 127.0.0.1 -> localhost is a DIFFERENT host name that reaches the same machine.
            origin.handler = { _ in LoopbackServer.Reply(status: 302, headers: [("Location", other.url("/f.img", host: "localhost"))]) }
            let (result, error, job) = download(target(origin.url("/start.img"), user: username, pass: password), options(tempRoot: isolatedTemp))
            defer { job.cleanup() }
            suite.expect(!other.requests.isEmpty, "the redirect was followed to the other host")
            suite.expect(other.requests.allSatisfy { $0.headers["authorization"] == nil },
                         "the other host received an Authorization header: \(other.requests.map { $0.headers["authorization"] ?? "-" })")
            suite.expect(result == nil && (error == .authRejected || error == .authRequired), "cross-host 401 must fail: \(String(describing: error))")
            suite.expect(origin.requests.allSatisfy { $0.headers["authorization"] == nil }, "origin saw no unasked credentials")
        }

        named("URLSource.testRedirectsAreBoundedAndNeverLeaveHttps") {
            let data = body(2_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { req in
                if req.path == "/final.img" { return LoopbackServer.Reply(body: data) }
                if req.path.hasPrefix("/hop") {
                    let n = Int(req.path.dropFirst(4)) ?? 0
                    return LoopbackServer.Reply(status: 302, headers: [("Location", "/hop\(n + 1)")])
                }
                if req.path == "/two" { return LoopbackServer.Reply(status: 301, headers: [("Location", "/mid")]) }
                if req.path == "/mid" { return LoopbackServer.Reply(status: 307, headers: [("Location", "/final.img")]) }
                if req.path == "/down" { return LoopbackServer.Reply(status: 302, headers: [("Location", "http://127.0.0.1:1/x.img")]) }
                if req.path == "/ftp" { return LoopbackServer.Reply(status: 302, headers: [("Location", "ftp://127.0.0.1/x.img")]) }
                if req.path == "/userinfo" { return LoopbackServer.Reply(status: 302, headers: [("Location", "https://evil:pw@127.0.0.1:\(server.port)/final.img")]) }
                return LoopbackServer.Reply(status: 404)
            }
            let (ok, e1, j1) = download(target(server.url("/two")), options(tempRoot: isolatedTemp))
            suite.expect(e1 == nil && ok?.sha256 == sha(data), "two redirects: \(String(describing: e1))")
            j1.cleanup()
            let (_, e2, _) = download(target(server.url("/hop0")), options(tempRoot: isolatedTemp))
            suite.expect(e2 == .tooManyRedirects, "endless redirects -> \(String(describing: e2))")
            let (_, e3, _) = download(target(server.url("/down")), options(tempRoot: isolatedTemp))
            if case .redirectRefused = e3 {} else { suite.expect(false, "https -> http must be refused, got \(String(describing: e3))") }
            let (_, e4, _) = download(target(server.url("/ftp")), options(tempRoot: isolatedTemp))
            suite.expect(e4 == .unsupportedProtocol("ftp"), "redirect to ftp -> \(String(describing: e4))")
            let (ok5, e5, j5) = download(target(server.url("/userinfo")), options(tempRoot: isolatedTemp))
            suite.expect(e5 == nil && ok5 != nil, "userinfo in a redirect is dropped, download proceeds: \(String(describing: e5))")
            j5.cleanup()
            suite.expect(server.requests.allSatisfy { $0.headers["authorization"] == nil }, "no Authorization anywhere")
        }

        named("URLSource.testHttpStatusErrors") {
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { req in LoopbackServer.Reply(status: req.path == "/gone" ? 404 : 503) }
            let (_, e1, j1) = download(target(server.url("/gone")), options(tempRoot: isolatedTemp))
            suite.expect(e1 == .httpStatus(404), "404 -> \(String(describing: e1))")
            suite.expect(j1.directory == nil, "temp removed after a refusal")
            let (_, e2, _) = download(target(server.url("/busy")), options(tempRoot: isolatedTemp))
            suite.expect(e2 == .httpStatus(503), "503 -> \(String(describing: e2))")
        }

        named("URLSource.testTruncatedBodyIsDetectedAndResumes") {
            let data = body(400_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            let lock = NSLock()
            var served = 0
            server.handler = { req in
                lock.lock(); defer { lock.unlock() }
                served += 1
                if let range = req.headers["range"], req.headers["if-range"] == "\"v1\"",
                   let start = Int(range.dropFirst("bytes=".count).dropLast()) {
                    return LoopbackServer.Reply(status: 206, headers: [("ETag", "\"v1\""),
                        ("Content-Range", "bytes \(start)-\(data.count - 1)/\(data.count)")], body: data.suffix(from: start))
                }
                var r = LoopbackServer.Reply(body: data)
                r.headers = [("ETag", "\"v1\"")]
                r.sendOnly = 150_000   // announces 400,000, delivers 150,000, closes
                return r
            }
            let job = FlashURLJob(target: target(server.url("/big.img")), options: options(tempRoot: isolatedTemp))
            defer { job.cleanup() }
            var first: FlashURLError?
            do { _ = try job.run() } catch { first = error as? FlashURLError }
            suite.expect(first?.isResumable == true, "a short body must be a resumable failure, got \(String(describing: first))")
            suite.expect(job.directory != nil, "the partial download is kept for a resume")
            var second: FlashURLResult?
            var secondError: Error?
            do { second = try job.run() } catch { secondError = error }
            suite.expect(secondError == nil, "resume error: \(String(describing: secondError))")
            suite.expect(second?.bytes == UInt64(data.count) && second?.sha256 == sha(data),
                         "resumed result \(String(describing: second?.bytes)) / \(String(describing: second?.sha256))")
            suite.expect(server.requests.last?.headers["range"]?.hasPrefix("bytes=") == true, "the second request is a Range request")
        }

        named("URLSource.testWrongContentLength") {
            let data = body(20_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            // Announces MORE than it sends and closes cleanly: never accepted as a complete image.
            server.handler = { req in
                var r = LoopbackServer.Reply(body: data)
                if req.path == "/long" { r.declaredLength = data.count + 5_000 }
                if req.path == "/short" { r.declaredLength = 12_000 }
                return r
            }
            let (okLong, eLong, _) = download(target(server.url("/long")), options(tempRoot: isolatedTemp))
            suite.expect(okLong == nil && eLong?.isResumable == true, "announced-longer body -> \(String(describing: eLong))")
            // Announces LESS than it sends: HTTP framing ends the body at the announced length, and the
            // hash is of exactly the bytes kept (what the pre-pass will prove again).
            let (okShort, eShort, jShort) = download(target(server.url("/short")), options(tempRoot: isolatedTemp))
            defer { jShort.cleanup() }
            if let okShort {
                suite.expect(okShort.bytes == 12_000 && okShort.sha256 == sha(data.prefix(12_000)),
                             "announced-shorter body keeps \(okShort.bytes) bytes")
            } else {
                suite.expect(eShort != nil, "announced-shorter body must be a clean result or an error")
            }
        }

        named("URLSource.testTransportGzipIsDecodedAndNamedForWhatIsOnDisk") {
            // An .img.gz served with Content-Encoding: gzip (common on object stores) is decoded by the
            // transport; the file must be named for the bytes actually on disk, not the URL's .gz.
            let raw = body(40_000, seed: 99)
            let tmp = isolatedTemp.appendingPathComponent("enc.img")
            try? raw.write(to: tmp)
            let gz = Process()
            gz.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gz.arguments = ["-k", "-f", tmp.path]
            try? gz.run(); gz.waitUntilExit()
            let zipped = (try? Data(contentsOf: URL(fileURLWithPath: tmp.path + ".gz"))) ?? Data()
            suite.expect(!zipped.isEmpty && zipped != raw, "fixture gzip made")
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in LoopbackServer.Reply(headers: [("Content-Encoding", "gzip")], body: zipped) }
            let (r, e, job) = download(target(server.url("/os.img.gz")), options(tempRoot: isolatedTemp))
            defer { job.cleanup() }
            suite.expect(e == nil, "download: \(String(describing: e))")
            suite.expect(r?.sha256 == sha(raw) && r?.bytes == UInt64(raw.count), "decoded bytes are what is on disk and hashed")
            suite.expect(r?.fileName == "download.img", "name \(String(describing: r?.fileName))")
        }

        named("URLSource.testNotEnoughSpaceIsRefusedBeforeDownloading") {
            let data = body(100_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in LoopbackServer.Reply(body: data) }
            var o = options(tempRoot: isolatedTemp)
            o.headroomBytes = 1_000_000
            o.freeSpace = { _ in 1_050_000 }   // image fits, image + headroom does not
            let (_, e, job) = download(target(server.url("/big.img")), o)
            if case .notEnoughSpace(let needed, let available) = e {
                suite.expect(needed == 1_100_000 && available == 1_050_000, "needed \(needed) available \(available)")
            } else { suite.expect(false, "expected notEnoughSpace, got \(String(describing: e))") }
            suite.expect(job.directory == nil, "nothing left behind")
            o.freeSpace = { _ in 1_100_000 }
            let (ok, e2, j2) = download(target(server.url("/big.img")), o)
            defer { j2.cleanup() }
            suite.expect(e2 == nil && ok != nil, "exactly enough space succeeds: \(String(describing: e2))")
        }

        named("URLSource.testCancelDeletesTheTempDirectory") {
            let data = body(6 * 1_048_576)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in var r = LoopbackServer.Reply(body: data); r.slowSliceDelay = 0.02; return r }
            var cancelNow = false
            let ownRoot = isolatedTemp.appendingPathComponent("cancel-root")
            try? FileManager.default.createDirectory(at: ownRoot, withIntermediateDirectories: true)
            let (r, e, job) = download(target(server.url("/slow.img")), options(tempRoot: ownRoot),
                                       cancel: { cancelNow }, progress: { got, _ in if got > 200_000 { cancelNow = true } })
            suite.expect(r == nil && e == .cancelled, "cancel -> \(String(describing: e))")
            suite.expect(job.directory == nil, "cancel removed the directory")
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: ownRoot.path)) ?? ["?"]
            suite.expect(leftovers.isEmpty, "temp root still holds \(leftovers)")
        }

        named("URLSource.testCleanupAndQuitHookRemoveTheFile") {
            let data = body(3_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { _ in LoopbackServer.Reply(body: data) }
            let (a, _, jobA) = download(target(server.url("/a.img")), options(tempRoot: isolatedTemp))
            let (b, _, jobB) = download(target(server.url("/b.img")), options(tempRoot: isolatedTemp))
            guard let pa = a?.path, let pb = b?.path else { suite.expect(false, "downloads failed"); return }
            suite.expect(FileManager.default.fileExists(atPath: pa), "file exists after success")
            jobA.cleanup()
            suite.expect(!FileManager.default.fileExists(atPath: pa), "cleanup() deleted it")
            FlashURLJob.cleanupAll()
            suite.expect(!FileManager.default.fileExists(atPath: pb), "cleanupAll() (quit) deleted the other")
            _ = jobB
        }

        named("URLSource.testNoSecretInLog") {  // B14
            let data = body(30_000)
            guard let origin = LoopbackServer.make(tls: true, suite) else { return }
            defer { origin.stop() }
            origin.handler = { req in
                if req.path.hasPrefix("/redir") {
                    return LoopbackServer.Reply(status: 302, headers: [("Location", "/real.img?sig=SIGVALUE-9f3a&who=\(username)")])
                }
                if req.path.hasPrefix("/real.img") {
                    return req.headers["authorization"] == basic()
                        ? LoopbackServer.Reply(body: data)
                        : LoopbackServer.Reply(status: 401, headers: [("WWW-Authenticate", "Basic realm=\"x\"")])
                }
                return LoopbackServer.Reply(status: 500, body: Data("oops \(password)".utf8))
            }
            let log = FlashLogStore(mirror: isolatedTemp.appendingPathComponent("secret-test.log"))
            var texts: [String] = []
            var temps: [String] = []
            // success, wrong password, no password, server failure, password typed into the URL itself
            let runs: [(String, String?, String?)] = [
                (origin.url("/redir?token=QUERYSECRET-77"), username, password),
                (origin.url("/redir?token=QUERYSECRET-77"), username, "not-the-password"),
                (origin.url("/redir?token=QUERYSECRET-77"), nil, nil),
                (origin.url("/boom?token=QUERYSECRET-77"), username, password),
            ]
            for (url, u, p) in runs {
                let (r, e, job) = download(target(url, user: u, pass: p), options(log: log, tempRoot: isolatedTemp))
                if let e { texts.append(e.message); texts.append("\(e)") }
                if let r { texts.append(r.displayURL); texts.append(r.path); temps.append(r.path) }
                if let dir = job.directory { temps.append(contentsOf: ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map { dir.path + "/" + $0 }) }
                job.cleanup()
            }
            // The password typed into the URL: must come out of the URL, the log and the error text.
            let embedded = "https://\(username):\(password)@127.0.0.1:\(origin.port)/redir?token=QUERYSECRET-77"
            let (r5, e5, j5) = download(target(embedded), options(log: log, tempRoot: isolatedTemp))
            if let e5 { texts.append(e5.message) }
            if let r5 { texts.append(r5.displayURL) }
            j5.cleanup()
            let wireBase64 = Data("\(username):\(password)".utf8).base64EncodedString()
            // Error text built from an underlying failure passes the job's sanitizer.
            let probe = FlashURLJob(target: target("https://127.0.0.1:1/x.img", user: username, pass: password),
                                    options: options(tempRoot: isolatedTemp))
            texts.append(probe.sanitize("proxy said \(password) / \(username) / \(wireBase64) at https://\(username):\(password)@h/x?k=QUERYSECRET-77"))
            let logText = log.lines.joined(separator: "\n")
            suite.expect(log.lines.count > 8, "the log recorded the steps (\(log.lines.count) lines)")
            let mirrorText = (try? String(contentsOf: isolatedTemp.appendingPathComponent("secret-test.log"), encoding: .utf8)) ?? ""
            for (label, haystack) in [("log", logText), ("mirror file", mirrorText), ("error/result text", texts.joined(separator: "\n")),
                                      ("temp paths", temps.joined(separator: "\n"))] {
                for secret in [password, username, wireBase64, "QUERYSECRET-77", "SIGVALUE-9f3a"] {
                    suite.expect(!haystack.contains(secret), "\(label) contains \(secret)")
                }
            }
            suite.expect(logText.contains("sig=***"), "query keys stay, values go: \(logText.split(separator: "\n").first(where: { $0.contains("sig=") }) ?? "none")")
        }

        named("URLSource.testNoCredentialOnDiskOrInTheRequestUnasked") {
            let data = body(4_000)
            guard let server = LoopbackServer.make(tls: true, suite) else { return }
            defer { server.stop() }
            server.handler = { req in
                req.headers["authorization"] == basic()
                    ? LoopbackServer.Reply(body: data)
                    : LoopbackServer.Reply(status: 401, headers: [("WWW-Authenticate", "Basic realm=\"x\"")])
            }
            let (r, e, job) = download(target(server.url("/a.img"), user: username, pass: password), options(tempRoot: isolatedTemp))
            defer { job.cleanup() }
            suite.expect(e == nil, "download: \(String(describing: e))")
            var found: [String] = []
            if let enumerator = FileManager.default.enumerator(atPath: isolatedTemp.path) {
                for case let rel as String in enumerator {
                    if rel.contains(password) || rel.contains(username) { found.append("name:" + rel) }
                    let full = isolatedTemp.appendingPathComponent(rel)
                    if let d = try? Data(contentsOf: full), String(decoding: d, as: UTF8.self).contains(password) { found.append("content:" + rel) }
                }
            }
            suite.expect(found.isEmpty, "credentials reached the disk: \(found)")
            suite.expect(r?.displayURL == "https://127.0.0.1:\(server.port)/a.img", "display URL \(String(describing: r?.displayURL))")
        }

        return count
    }
}
