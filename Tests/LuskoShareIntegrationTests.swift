// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files against a real rclone, a local S3 server and a stub link server. Run it through
// `Tests/LuskoShareIntegration.sh`, which starts the servers; on its own this group is skipped.

import Foundation

private final class MemoryKeychain: LuskoCloudKeychainStoring {
    private var value: Data?
    func read() -> LuskoCloudKeychainRead { value.map { .found($0) } ?? .notFound }
    func add(_ passphrase: Data) -> Int32 {
        value = passphrase
        return 0
    }
}

enum LuskoShareIntegrationTests {
    static func run(_ suite: TestSuite) {
        guard let setup = ProcessInfo.processInfo.environment["LUSKO_SHARE_IT"]?.components(separatedBy: "|"),
              setup.count == 8 else {
            suite.skip("needs the servers: Tests/LuskoShareIntegration.sh")
            return
        }
        do { try check(suite, setup) } catch { suite.expect(false, "the check threw: \(error)") }
        do { try failingUploads(suite, setup) } catch { suite.expect(false, "the failing-upload check threw: \(error)") }
    }

    private static func check(_ suite: TestSuite, _ setup: [String]) throws {
        func check(_ condition: Bool, _ what: String) {
            print((condition ? "ok    " : "FAIL  ") + what)
            suite.expect(condition, what)
        }
        func fetch(_ link: String) -> (Int, Data) {
            let done = DispatchSemaphore(value: 0)
            var result = (0, Data())
            URLSession(configuration: .ephemeral).dataTask(with: URL(string: link)!) { data, response, _ in
                result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data())
                done.signal()
            }.resume()
            done.wait()
            return result
        }

        let work = setup[0], helper = setup[1]
        let s3 = "http://127.0.0.1:" + setup[2]
        let linkServer = "http://127.0.0.1:" + setup[3] + "/s"
        let paths = LuskoCloudPaths.make(variant: .developer, home: work + "/h")!
        let supervisor = LuskoRcloneSupervisor(
            paths: paths, helper: .available(path: helper), keychain: MemoryKeychain(),
            randomBytes: { count in (0..<count).map { _ in UInt8.random(in: .min ... .max) } })
        defer { _ = supervisor.stop(force: true) }

        var account = LuskoCloudAccount(id: "test", label: "Test S3", type: .s3, mountName: "Test")
        account.createdAt = "2026-01-01T00:00:00Z"
        func transport() throws -> LuskoRcTransport {
            guard case .success(let rc) = supervisor.ensureRunning() else { throw LuskoShareError.helper }
            return (rc as! LuskoUnixSocketTransport).withTimeout(30)
        }
        _ = try transport().send(LuskoRcRequest(.configCreate, [
            "name": .string(account.remote), "type": .string("s3"),
            "parameters": .object(["provider": .string("Other"), "access_key_id": .string("testkey"),
                                   "secret_access_key": .string("testsecret"), "endpoint": .string(s3),
                                   "region": .string("us-east-1"), "force_path_style": .string("true")])]))

        var server: String? = linkServer
        var clock = Date()
        func makeEngine() -> LuskoShareEngine {
            LuskoShareEngine(.init(
                transport: transport, accounts: { [account] },
                ledger: LuskoShareLedger(path: paths.supportDirectory + "/share-ledger.json"),
                stagingDirectory: paths.supportDirectory + "/share-staging",
                configuredLinkServer: { server }, now: { clock }, pollInterval: 0.05))
        }
        let engine = makeEngine()

        func makeFile(_ name: String, _ bytes: Data) -> URL {
            let url = URL(fileURLWithPath: work + "/originals/" + name)
            try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! bytes.write(to: url)
            return url
        }
        func request(_ urls: [URL], _ expiry: LuskoShareExpiry = .never) -> LuskoShareRequest {
            LuskoShareRequest(urls: urls, accountID: "test", expiry: expiry, zip: false, bucket: "box")
        }
        func cloudFiles(_ id: String) -> [String] {
            let base = work + "/s3/box/Lusko Shared/" + id
            return (FileManager.default.subpaths(atPath: base) ?? []).filter {
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: base + "/" + $0, isDirectory: &directory) && !directory.boolValue
            }.sorted()
        }

        // Upload, short link, fetch.
        let bytes = Data((0..<700_000).map { _ in UInt8.random(in: .min ... .max) })
        let source = makeFile("Été report (final).bin", bytes)
        let first = try engine.share(request([source], .week)).get()
        check(cloudFiles(first.record.id) == ["Été report (final).bin"], "one copy in its own folder: \(cloudFiles(first.record.id))")
        check(!first.shortLinkFailed && first.record.bestLink!.hasPrefix(linkServer), "a short link: \(first.record.bestLink ?? "-")")
        let viaShort = fetch(first.record.bestLink!)
        check(viaShort.0 == 200 && viaShort.1 == bytes, "the short link returns the same bytes (\(viaShort.0), \(viaShort.1.count))")
        let full = first.record.link!
        check(fetch(full).1 == bytes, "so does the signed link")
        check(first.record.files[0].hashes?["md5"] != nil, "the cloud's hash is recorded")

        // An unrelated file in the same folder survives Stop sharing.
        let theirs = work + "/s3/box/Lusko Shared/" + first.record.id + "/theirs.txt"
        try! Data("not Lusko's".utf8).write(to: URL(fileURLWithPath: theirs))
        check(engine.stopSharing(first.record.id) == .stopped, "stopped")
        check(fetch(full).0 == 404, "the full link fails now (\(fetch(full).0))")
        check(fetch(first.record.bestLink!).0 == 404, "the short link fails now")
        check(cloudFiles(first.record.id) == ["theirs.txt"], "the unrelated file survives: \(cloudFiles(first.record.id))")
        check((try? Data(contentsOf: source)) == bytes, "the original is unchanged")

        // A replaced copy is left.
        let second = try engine.share(request([makeFile("keep.txt", Data("mine".utf8))])).get()
        try! Data("someone else's text".utf8).write(to: URL(fileURLWithPath: work + "/s3/box/Lusko Shared/" + second.record.id + "/keep.txt"))
        let kept = engine.stopSharing(second.record.id)
        check(kept == .incomplete(shortLinkRemains: false, copyRemains: true, note: .changed)
              && cloudFiles(second.record.id) == ["keep.txt"], "a copy that changed is left: \(kept)")
        engine.forget(second.record.id)

        // Link server down: the full link, and a short one later.
        server = "http://127.0.0.1:1/s"
        let down = try engine.share(request([makeFile("down.txt", Data("abc".utf8))])).get()
        check(down.shortLinkFailed && down.record.bestLink == down.record.link, "server down gives the full link")
        check(fetch(down.record.bestLink!).1 == Data("abc".utf8), "which works")
        server = linkServer
        let shortened = try engine.makeShortLink(down.record.id).get()
        check(fetch(shortened.bestLink!).1 == Data("abc".utf8), "Get short link, later")
        _ = engine.stopSharing(down.record.id)

        // A folder is zipped; expiry is done at the next launch.
        _ = makeFile("trip/a.txt", Data("a".utf8))
        _ = makeFile("trip/b/c.txt", Data("c".utf8))
        let zipped = try engine.share(request([URL(fileURLWithPath: work + "/originals/trip")], .day)).get()
        check(cloudFiles(zipped.record.id) == ["trip.zip"], "a folder is one zip: \(cloudFiles(zipped.record.id))")
        check(fetch(zipped.record.bestLink!).1.starts(with: Data("PK".utf8)), "and downloads as a zip")
        clock = clock.addingTimeInterval(86_401)
        makeEngine().processDue()
        check(cloudFiles(zipped.record.id).isEmpty && fetch(zipped.record.link!).0 == 404, "expired: copy and link gone")

        // Cancel a large upload.
        let large = makeFile("large.bin", Data(count: 300_000_000))
        var cancelled = request([large])
        cancelled.id = LuskoShareEngine.newToken()
        let result = engine.share(cancelled) { id, _, total in if total > 0 { engine.cancel(id) } }
        check(result == .failure(.cancelled), "cancel: \(result)")
        Thread.sleep(forTimeInterval: 2)
        check(cloudFiles(cancelled.id!).filter { !$0.hasSuffix(".partial") }.isEmpty, "nothing left of it: \(cloudFiles(cancelled.id!))")

        // The helper dies mid-upload (network loss, crash): nothing untracked stays.
        var dying = request([large])
        dying.id = LuskoShareEngine.newToken()
        var killed = false
        let lost = engine.share(dying) { _, _, total in
            if total > 0, !killed, let pid = supervisor.runningPID { killed = true; kill(pid, SIGKILL) }
        }
        if case .failure = lost { check(true, "helper killed mid-upload: the share fails (\(lost))") }
        else { check(false, "helper killed mid-upload: \(lost)") }
        clock = clock.addingTimeInterval(LuskoShareEngine.retryInterval + 1)
        for _ in 0..<3 { makeEngine().processDue(); clock = clock.addingTimeInterval(LuskoShareEngine.retryInterval + 1) }
        check(cloudFiles(dying.id!).isEmpty, "and leaves nothing: \(cloudFiles(dying.id!))")
        let left = makeEngine().ledger.records()
        check(left.isEmpty, "the ledger is empty: \(left.map { "\($0.name) \($0.phase)" })")

        // The real link service (lusko-links), which checks the destination itself.
        if setup[4].isEmpty {
            suite.skip("no lusko-links checkout: the real link service was not exercised")
            return
        }
        server = setup[4]
        let live = try engine.share(request([makeFile(String(repeating: "ü", count: 100) + " & #1?.txt",
                                                      Data("real".utf8))], .day)).get()
        check(live.record.link!.utf8.count <= 2048 && live.record.link!.allSatisfy(\.isASCII),
              "the signed link fits the service: \(live.record.link!.utf8.count) bytes of ASCII")
        check(!live.shortLinkFailed && live.record.bestLink!.hasPrefix(setup[4]),
              "the real service accepts it: \(live.record.bestLink ?? "-")")
        let through = fetch(live.record.bestLink!)
        check(through.0 == 200 && through.1 == Data("real".utf8), "and redirects to the same bytes (\(through.0))")
        check(engine.stopSharing(live.record.id) == .stopped, "stopped through the real service")
        let after = fetch(live.record.bestLink!).0
        check(after == 404 || after == 410, "its short link is dead (\(after))")
    }

    /// Uploads that really fail: a mounted account whose server refuses writes, and a share to a port nothing
    /// listens on. Both must say so, and Retry must go through once the server takes the file.
    private static func failingUploads(_ suite: TestSuite, _ setup: [String]) throws {
        func check(_ condition: Bool, _ what: String) {
            print((condition ? "ok    " : "FAIL  ") + what)
            suite.expect(condition, what)
        }
        let work = setup[0], helper = setup[1], serverRclone = setup[5], port = setup[6], deadPort = setup[7]
        let manager = FileManager.default
        for folder in ["dav", "mnt", "u"] {
            try manager.createDirectory(atPath: work + "/" + folder, withIntermediateDirectories: true)
        }
        func serve(readOnly: Bool) throws -> Process {
            let server = Process()
            server.executableURL = URL(fileURLWithPath: serverRclone)
            server.arguments = ["serve", "webdav", work + "/dav", "--addr", "127.0.0.1:" + port,
                                "--config", work + "/none.conf", "--dir-cache-time", "0"]
                + (readOnly ? ["--read-only"] : [])
            server.standardOutput = FileHandle.nullDevice
            server.standardError = FileHandle.nullDevice
            try server.run()
            Thread.sleep(forTimeInterval: 0.5)
            return server
        }
        var server = try serve(readOnly: true)
        defer { server.terminate() }

        let paths = LuskoCloudPaths.make(variant: .developer, home: work + "/u")!
        let supervisor = LuskoRcloneSupervisor(
            paths: paths, helper: .available(path: helper), keychain: MemoryKeychain(),
            randomBytes: { count in (0..<count).map { _ in UInt8.random(in: .min ... .max) } })
        defer { _ = supervisor.stop(force: true) }
        func transport() throws -> LuskoRcTransport {
            guard case .success(let rc) = supervisor.ensureRunning() else { throw LuskoShareError.helper }
            return (rc as! LuskoUnixSocketTransport).withTimeout(30)
        }
        func webdav(_ name: String, _ url: String) throws {
            _ = try transport().send(LuskoRcRequest(.configCreate, [
                "name": .string(name), "type": .string("webdav"),
                "parameters": .object(["url": .string(url), "vendor": .string("other")])]))
        }
        try webdav("refusing", "http://127.0.0.1:" + port)

        let mountPoint = work + "/mnt/Box"
        let system = IntegrationSystem()
        var options = LuskoMountEngine.Options()
        var lines: [String] = []
        options.log = { lines.append($0) }
        let engine = LuskoMountEngine(
            paths: paths, store: system, runner: system, environment: system,
            transport: { _ in (try? transport()).map { .success($0) } ?? .failure(.helperUnavailable) }, options: options)
        defer { _ = engine.unmount(accountID: "box", force: true); engine.stopWatching() }
        var request = LuskoMountRequest(accountID: "box", mountPoint: mountPoint)
        request.fs = "refusing:"
        check(engine.mount(request) == .done, "the account mounts")
        try Data("hello".utf8).write(to: URL(fileURLWithPath: mountPoint + "/private-name.txt"))

        func wait(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                engine.tick()
                if done() { return true }
                Thread.sleep(forTimeInterval: 0.5)
            }
            return false
        }
        func failure() -> LuskoCloudUploadFailure? { engine.snapshot(for: "box").uploadFailure }
        check(wait(60) { failure() != nil }, "a server that refuses the write shows as failing")
        check(failure()?.files == 1 && engine.snapshot(for: "box").chip() == .uploadFailing(1), "one file, and the chip says so")
        check(!lines.isEmpty && !lines.joined().contains("private-name"), "logged without the file name: \(lines)")

        server.terminate()
        server.waitUntilExit()
        server = try serve(readOnly: false)
        engine.retryUploads(accountID: "box")
        check(failure() == nil, "Retry clears the failure")
        // The delay after several failures is far longer than this: only Retry gets the file there now.
        check(wait(10) { engine.snapshot(for: "box").pendingUploads == 0 }, "and the retried upload goes through")
        check(manager.fileExists(atPath: work + "/dav/private-name.txt"), "the file reached the server")

        try silentSFTP(suite, serverRclone: serverRclone, port: deadPort, work: work, engine: engine,
                       transport: transport)

        try webdav("lusko-dead", "http://127.0.0.1:" + deadPort)
        var account = LuskoCloudAccount(id: "dead", label: "Dead", type: .s3, mountName: "Dead")
        account.createdAt = "2026-01-01T00:00:00Z"
        _ = try transport().send(LuskoRcRequest(.configCreate, [
            "name": .string(account.remote), "type": .string("s3"),
            "parameters": .object(["provider": .string("Other"), "access_key_id": .string("k"),
                                   "secret_access_key": .string("s"), "endpoint": .string("http://127.0.0.1:" + deadPort),
                                   "force_path_style": .string("true")])]))
        let share = LuskoShareEngine(.init(
            transport: transport, accounts: { [account] },
            ledger: LuskoShareLedger(path: paths.supportDirectory + "/share-ledger.json"),
            stagingDirectory: paths.supportDirectory + "/share-staging", wantsShortLinks: { false }, pollInterval: 0.1))
        let file = URL(fileURLWithPath: work + "/u/share.txt")
        try Data("hello".utf8).write(to: file)
        let began = Date()
        let result = share.share(LuskoShareRequest(urls: [file], accountID: "dead", expiry: .never, zip: false, bucket: "box"))
        check(result == .failure(.network), "a share to a dead server fails as unreachable: \(result)")
        check(Date().timeIntervalSince(began) < 60, "and soon: \(Int(Date().timeIntervalSince(began))) s")
    }
}

private extension LuskoShareIntegrationTests {
    /// A mounted SFTP account whose server goes away: rclone needs minutes to fail one try, Lusko must not.
    static func silentSFTP(_ suite: TestSuite, serverRclone: String, port: String, work: String,
                           engine: LuskoMountEngine, transport: () throws -> LuskoRcTransport) throws {
        try FileManager.default.createDirectory(atPath: work + "/sftp", withIntermediateDirectories: true)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: serverRclone)
        server.arguments = ["serve", "sftp", work + "/sftp", "--addr", "127.0.0.1:" + port, "--user", "u",
                            "--pass", "p", "--config", work + "/none.conf"]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }
        Thread.sleep(forTimeInterval: 1)
        _ = try transport().send(LuskoRcRequest(.configCreate, [
            "name": .string("sftpbox"), "type": .string("sftp"),
            "parameters": .object(["host": .string("127.0.0.1"), "port": .string(port), "user": .string("u"),
                                   "pass": .string("p")]),
            "opt": .object(["obscure": .bool(true), "nonInteractive": .bool(true)])]))
        let mountPoint = work + "/mnt/Sftp"
        var request = LuskoMountRequest(accountID: "sftp", mountPoint: mountPoint)
        request.fs = "sftpbox:"
        let mounted = engine.mount(request) == .done
        suite.expect(mounted, "the SFTP account mounts")
        defer { _ = engine.unmount(accountID: "sftp", force: true) }
        guard mounted else { return }
        _ = try FileManager.default.contentsOfDirectory(atPath: mountPoint)
        server.terminate()
        server.waitUntilExit()
        try Data("hello".utf8).write(to: URL(fileURLWithPath: mountPoint + "/late.txt"))
        let began = Date()
        while Date().timeIntervalSince(began) < 90, engine.snapshot(for: "sftp").uploadFailure == nil {
            engine.tick()
            Thread.sleep(forTimeInterval: 2)
        }
        let took = Int(Date().timeIntervalSince(began))
        print("SFTP server gone: reported after \(took) s")
        suite.expect(engine.snapshot(for: "sftp").uploadFailure?.reason == .network && took < 60,
                     "a gone SFTP server is reported in under a minute: \(took) s")
    }
}

/// The real mount table and `mount_nfs`, with the mount state in memory.
private final class IntegrationSystem: LuskoCommandRunning, LuskoMountEnvironment, LuskoMountStateStoring {
    private var state = LuskoCloudStateFile()

    func load() -> LuskoCloudStateFile? { state }
    func update(_ change: (inout LuskoCloudStateFile) -> Void) -> Bool { change(&state); return true }

    func run(_ argv: [String], deadline: TimeInterval) -> LuskoCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: argv[0])
        // Kept out of the Finder sidebar of the machine that runs the check.
        process.arguments = argv[0].hasSuffix("mount_nfs") ? ["-o", "nobrowse"] + argv.dropFirst() : Array(argv.dropFirst())
        do { try process.run() } catch { return .init(exit: nil, timedOut: false, output: "") }
        let end = Date().addingTimeInterval(deadline)
        while process.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { process.terminate(); return .init(exit: nil, timedOut: true, output: "") }
        return .init(exit: process.terminationStatus, timedOut: false, output: "")
    }

    func mountTable() -> [String] {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return [] }
        return (0..<Int(count)).map { index in
            withUnsafeBytes(of: buffer[index].f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
    }
    func inspect(mountPoint: String) -> LuskoMountPointFacts { .absent }
    func createMountPoint(_ path: String) -> Bool { ensureDirectory(path) }
    func ensureDirectory(_ path: String) -> Bool {
        (try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)) != nil
    }
    func isPortFree(_ port: Int) -> Bool { true }
    var uid: UInt32 { getuid() }
    var gid: UInt32 { getgid() }
    func now() -> Date { Date() }
    func sleep(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}
