// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files: the ledger, the delete guard, the link fallback and expiry, with the SHIPPED engine over a cloud
// held in memory. `./build.sh --test-suite=lusko-share`. The same engine against a real rclone and a local S3
// server: `Tests/LuskoShareIntegration.sh`.

import Foundation

/// The rc calls Share Files makes, over a dictionary. It refuses what a provider refuses (rmdir of a folder
/// that is not empty) and knows no purge.
private final class FakeCloud: LuskoRcTransport {
    struct Object { var size: Int; var modified: String; var id: String }
    var files: [String: Object] = [:]
    var folders: Set<String> = []
    var calls: [LuskoRcMethod] = []
    /// The remote each kind of call was last made with.
    var remotes: [LuskoRcMethod: String] = [:]
    var linkLifetime: String?
    var deleted: [String] = []
    var onCopy: (() -> Void)?
    /// What was really read for each upload, links followed as rclone would.
    var received: [String] = []
    var copyHangs = false
    /// What `core/stats` says has gone up, asked each poll.
    var sentBytes: (() -> Int)?
    var failing: Set<LuskoRcMethod> = []
    private var nextID = 0

    func put(_ path: String, size: Int, modified: String = "2026-01-01T00:00:00Z") {
        nextID += 1
        files[path] = Object(size: size, modified: modified, id: "id\(nextID)")
        var parts = path.split(separator: "/").dropLast()
        while !parts.isEmpty { folders.insert(parts.joined(separator: "/")); parts = parts.dropLast() }
    }

    func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue {
        calls.append(request.method)
        if failing.contains(request.method) { throw LuskoRcError.classify(status: 500, body: #"{"error":"dial tcp: refused"}"#) }
        let params = request.params
        remotes[request.method] = params["fs"]?.stringValue
        let remote = params["remote"]?.stringValue ?? ""
        let missing = LuskoRcError.classify(status: 404, body: #"{"error":"directory not found"}"#)
        switch request.method {
        case .copyFile:
            onCopy?()
            let source = params["srcFs"]!.stringValue! + "/" + params["srcRemote"]!.stringValue!
            received.append((try? String(contentsOfFile: source, encoding: .utf8)) ?? "")
            let attributes = try FileManager.default.attributesOfItem(atPath: source)
            if !copyHangs {
                put(params["dstRemote"]!.stringValue!, size: (attributes[.size] as! NSNumber).intValue,
                    modified: ISO8601DateFormatter().string(from: attributes[.modificationDate] as! Date))
            }
            return .object(["jobid": .int(1)])
        case .jobStatus: return .object(["finished": .bool(!copyHangs), "success": .bool(true)])
        case .jobList: return .object(["runningIds": .array([])])
        case .jobStopGroup: return .object([:])
        case .list:
            let under = files.keys.filter { $0.hasPrefix(remote + "/") }
            let subfolders = folders.filter { $0.hasPrefix(remote + "/") }
            if under.isEmpty && !folders.contains(remote) { throw missing }
            var items: [LuskoJSONValue] = under.map { path in
                let object = files[path]!
                return .object(["Path": .string(path), "IsDir": .bool(false), "Size": .int(object.size),
                                "ModTime": .string(object.modified), "ID": .string(object.id)])
            }
            items += subfolders.map { .object(["Path": .string($0), "IsDir": .bool(true), "Size": .int(-1)]) }
            return .object(["list": .array(items)])
        case .deleteFile:
            guard files.removeValue(forKey: remote) != nil else { throw missing }
            deleted.append(remote)
            return .object([:])
        case .removeEmptyFolder:
            if files.keys.contains(where: { $0.hasPrefix(remote + "/") }) || folders.contains(where: { $0.hasPrefix(remote + "/") }) {
                throw LuskoRcError.classify(status: 500, body: #"{"error":"directory not empty"}"#)
            }
            guard folders.remove(remote) != nil else { throw missing }
            return .object([:])
        case .publicLink:
            linkLifetime = params["expire"]?.stringValue
            return .object(["url": .string("https://drive.google.com/open?id=abc")])
        case .stats:
            return .object(["bytes": .int(sentBytes?() ?? 0)])
        default: return .object([:])
        }
    }
}

private final class Bench {
    let root: URL
    let cloud = FakeCloud()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var linkServer: String?
    var wantsShortLinks = true
    var accounts: [LuskoCloudAccount]
    let ledger: LuskoShareLedger

    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-share-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var drive = LuskoCloudAccount(id: "drive", label: "Drive", type: .drive, mountName: "Drive")
        drive.createdAt = "2026-01-01T00:00:00Z"
        accounts = [drive]
        ledger = LuskoShareLedger(path: root.appendingPathComponent("ledger.json").path)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// A new engine over the same disk and cloud is what a relaunch is.
    func engine() -> LuskoShareEngine {
        LuskoShareEngine(.init(
            transport: { [unowned self] in cloud }, accounts: { [unowned self] in accounts }, ledger: ledger,
            stagingDirectory: root.appendingPathComponent("staging").path,
            configuredLinkServer: { [unowned self] in linkServer },
            // Only a bench that names a server asks one: a test must never reach the live lusko.io.
            wantsShortLinks: { [unowned self] in wantsShortLinks && linkServer != nil },
            links: LuskoShareLinkClient(timeout: 1), now: { [unowned self] in clock }, pollInterval: 0.01))
    }

    func file(_ name: String, _ text: String = "hello") -> URL {
        let url = root.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func request(_ urls: [URL], expiry: LuskoShareExpiry = .never, zip: Bool = false) -> LuskoShareRequest {
        LuskoShareRequest(urls: urls, accountID: "drive", expiry: expiry, zip: zip, bucket: nil)
    }

    func share(_ engine: LuskoShareEngine, _ urls: [URL], expiry: LuskoShareExpiry = .never) -> LuskoShareRecord? {
        try? engine.share(request(urls, expiry: expiry)).get().record
    }

    func folder(_ record: LuskoShareRecord) -> String { "Lusko Shared/" + record.id }
}

enum LuskoShareTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("paths", paths), ("guardVerdicts", guardVerdicts), ("ledger", ledger), ("damagedLedger", damagedLedger),
            ("shareAndStop", shareAndStop), ("leftAlone", leftAlone), ("interrupted", interrupted),
            ("cancel", cancel), ("noAnswer", noAnswer), ("stalled", stalled), ("retry", retry), ("expiry", expiry), ("linkFallback", linkFallback),
            ("sources", sources), ("strings", strings), ("emptyFolder", emptyFolder), ("s3Expiry", s3Expiry),
            ("shortLinkEnds", shortLinkEnds), ("shortLinksOff", shortLinksOff), ("display", display),
            ("placement", placement), ("asksFirst", asksFirst), ("askOnlyOnce", askOnlyOnce), ("askShowsWhatIsShared", askShowsWhatIsShared), ("swappedAfterYes", swappedAfterYes),
            ("swappedAfterCheck", swappedAfterCheck), ("approvedCopyIsCleaned", approvedCopyIsCleaned),
        ]
        for (name, body) in cases { suite.run("LuskoShareTests.\(name)") { body(suite) } }
    }

    // MARK: Requests from other apps (the Finder menu item)

    @MainActor
    private final class Asker {
        var shown: LuskoShareQuestion?
        var shared: [(urls: [URL], account: String)] = []
        var refusals: [LuskoShareError] = []
        var setups = 0
        var offers: [(Bool) -> Void] = []
        var installed = true
        var account: LuskoShareAccount? = .init(id: "a", label: "Home", provider: .dropbox, providerName: "Dropbox", bucket: nil)
        lazy var gate = LuskoShareRequests(.init(
            isInstalled: { self.installed }, offerToTurnOn: { self.offers.append($0) }, account: { self.account },
            showSetup: { self.setups += 1 }, show: { self.shown = $0 }, refuse: { self.refusals.append($0) },
            share: { self.shared.append(($0.map(\.url), $1)) }))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-ask-\(UUID().uuidString)")
            .resolvingSymlinksInPath()

        func file(_ path: String) -> URL {
            let url = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("x".utf8).write(to: url)
            return url
        }
        func clean() { try? FileManager.default.removeItem(at: folder) }
    }

    static func asksFirst(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let asker = Asker()
            defer { asker.clean() }
            let plan = asker.file("plan.txt")
            asker.gate.receive([plan])
            suite.expect(asker.shared.isEmpty, "nothing is shared by asking")
            suite.expect(asker.shown?.items.map(\.name) == ["plan.txt"] && asker.shown?.account.label == "Home", "the question says what and where")
            let first = asker.shown?.id ?? -1
            asker.gate.answer(first, share: false)
            suite.expect(asker.shared.isEmpty && asker.shown == nil, "Cancel shares nothing and closes")
            asker.gate.answer(first, share: true)
            suite.expect(asker.shared.isEmpty, "a cancelled question cannot be answered again")

            asker.gate.receive([plan])
            asker.gate.answer(first, share: true)
            suite.expect(asker.shared.isEmpty, "a late click on the old question does not answer the new one")
            asker.gate.answer(asker.shown?.id ?? -1, share: true)
            suite.expect(asker.shared.count == 1 && asker.shared.first?.urls == [plan] && asker.shared.first?.account == "a",
                         "Share shares exactly what was shown, once")

            asker.installed = false
            asker.gate.receive([plan])
            asker.gate.receive([plan])
            suite.expect(asker.offers.count == 1 && asker.shown == nil, "off: one offer to turn it on, however often it is called")
            asker.installed = true
            asker.offers.first?(true)
            suite.expect(asker.shared.count == 1 && asker.shown != nil, "turning it on still asks about the files")
            asker.gate.answer(asker.shown?.id ?? -1, share: false)

            asker.account = nil
            asker.gate.receive([plan])
            suite.expect(asker.setups == 1 && asker.shown == nil && asker.shared.count == 1, "no account: says what is missing")
        }
    }

    static func askOnlyOnce(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let asker = Asker()
            defer { asker.clean() }
            let first = asker.file("holiday.jpg"), second = asker.file("secret.txt")
            asker.gate.receive([first])
            let id = asker.shown?.id
            for _ in 0..<20 { asker.gate.receive([second]) }
            suite.expect(asker.shown?.id == id && asker.shown?.items.map(\.name) == ["holiday.jpg"],
                         "a second request does not replace the files in the open question")
            suite.expect(asker.shown?.turnedAnotherAway == true, "the open question says one was turned away")
            asker.gate.answer(id ?? -1, share: true)
            suite.expect(asker.shared.map(\.urls) == [[first]], "only the shown file is shared")
            suite.expect(asker.shown == nil, "the ones turned away do not queue up behind it")
        }
    }

    static func askShowsWhatIsShared(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            let asker = Asker(), files = FileManager.default
            defer { asker.clean() }
            let secret = asker.file("private/secret.txt"), photo = asker.file("photos/cat.jpg")
            // A harmless name that leads somewhere else is shown as what it leads to.
            let disguise = asker.folder.appendingPathComponent("photos/dog.jpg")
            try? files.createSymbolicLink(at: disguise, withDestinationURL: secret)
            asker.gate.receive([disguise])
            suite.expect(asker.shown?.items.first?.name == "secret.txt" && asker.shown?.items.first?.place.hasSuffix("/private") == true,
                         "a link is shown as the file it leads to")
            asker.gate.answer(asker.shown?.id ?? -1, share: false)

            // Swapped for a link after it was shown.
            asker.gate.receive([photo])
            try? files.removeItem(at: photo)
            try? files.createSymbolicLink(at: photo, withDestinationURL: secret)
            asker.gate.answer(asker.shown?.id ?? -1, share: true)
            suite.expect(asker.shared.isEmpty && asker.refusals == [.changedWhileAsking], "a file swapped while asking is not shared")

            // The account changed while the question named another one.
            asker.gate.receive([secret])
            asker.account = .init(id: "b", label: "Work", provider: .drive, providerName: "Google Drive", bucket: nil)
            asker.gate.answer(asker.shown?.id ?? -1, share: true)
            suite.expect(asker.shared.isEmpty && asker.refusals.count == 2, "another account than the one shown is not used")

            asker.gate.receive([asker.folder.appendingPathComponent("gone.txt")])
            suite.expect(asker.shown == nil && asker.refusals.last == .unreadable("gone.txt"), "a missing file is refused")

            // Files from several folders: one from each comes first, and a folder is called one.
            let many = (1...6).map { asker.file("photos/\($0).jpg") }
            asker.gate.receive(many + [secret, asker.folder.appendingPathComponent("private")])
            let ordered = asker.shown?.listed ?? []
            suite.expect(ordered.prefix(3).map(\.name) == ["1.jpg", "secret.txt", "private"] && ordered.count == 8,
                         "every folder shows among the first rows")
            suite.expect(ordered.map(\.isFolder) == [false, false, true, false, false, false, false, false], "folders are marked")
            suite.expect(ordered[1].place.hasSuffix("/private") && ordered[0].place.hasSuffix("/photos"), "each says its folder")
            asker.gate.answer(asker.shown?.id ?? -1, share: false)

            // A private file last among hundreds is still in the list, and what is listed is what is shared.
            asker.account = .init(id: "a", label: "Home", provider: .dropbox, providerName: "Dropbox", bucket: nil)
            let crowd = (1...300).map { asker.file("crowd/\($0).jpg") } + [secret]
            asker.gate.receive(crowd)
            let listed = asker.shown?.listed ?? []
            suite.expect(listed.count == 301 && Set(listed.map(\.url)) == Set(crowd), "no item is dropped from the list")
            asker.gate.answer(asker.shown?.id ?? -1, share: true)
            suite.expect(asker.shared.last.map { Set($0.urls) } == Set(crowd), "everything listed is what is shared")

            suite.expect(LuskoShareQuestion.readable("a\u{202E}gpj.exe\n") == "a\u{FFFD}gpj.exe\u{FFFD}",
                         "marks that disguise a name are shown as such")
        }
        let german = LuskoShareStrings(language: .de), english = LuskoShareStrings.english
        let words: [(LuskoShareStrings) -> String] = [
            { $0.askTitle(count: 1, isFolder: false) }, { $0.askTitle(count: 1, isFolder: true) },
            { $0.askTitle(count: 3, isFolder: false) }, { $0.askDetail }, { $0.askWholeFolder },
            { $0.askCount(1) }, { $0.askCount(3) }, { $0.askNotYou }, { $0.askTurnedAway }, { $0.askCancel }, { $0.offButton }]
        for word in words { suite.expect(word(german) != word(english), "German for \(word(english))") }
        suite.expect(english.askDetail.contains("Anyone with the link can open it"), "says who can open it")
    }

    /// The engine checks what was agreed to right before it reads, so a swap after Share is clicked does not work either.
    static func swappedAfterYes(_ suite: TestSuite) {
        let bench = Bench(), engine = bench.engine(), files = FileManager.default
        let secret = bench.file("private/cat.jpg", "secret")
        func shares(_ url: URL, swap: () -> Void) -> Result<LuskoShareOutcome, LuskoShareError>? {
            guard let agreed = LuskoShareIdentity(url) else { return nil }
            swap()
            var request = bench.request([url])
            request.identities = [agreed]
            return engine.share(request) { _, _, _ in }
        }
        func refused(_ result: Result<LuskoShareOutcome, LuskoShareError>?) -> Bool {
            if case .failure(.changedWhileAsking)? = result { return true } else { return false }
        }

        let linked = bench.file("one/cat.jpg")
        suite.expect(refused(shares(linked) {
            try? files.removeItem(at: linked)
            try? files.createSymbolicLink(at: linked, withDestinationURL: secret)
        }), "an item that became a link is not followed")

        let replaced = bench.file("two/cat.jpg")
        suite.expect(refused(shares(replaced) {
            try? files.removeItem(at: replaced)
            try? files.copyItem(at: secret, to: replaced)
        }), "another file under the same name is refused")

        let moved = bench.file("three/cat.jpg")
        suite.expect(refused(shares(moved) {
            try? files.removeItem(at: moved.deletingLastPathComponent())
            try? files.createSymbolicLink(at: moved.deletingLastPathComponent(), withDestinationURL: secret.deletingLastPathComponent())
        }), "a folder on the way swapped for a link is refused")
        suite.expect(bench.cloud.files.isEmpty && bench.ledger.records().isEmpty, "nothing was uploaded: \(bench.cloud.files.keys)")

        _ = bench.file("four/inside.txt")
        let folder = bench.root.appendingPathComponent("four")
        if case .success? = shares(folder, swap: {}) {} else { suite.expect(false, "a folder nobody touched is shared") }
        var short = bench.request([linked])
        short.identities = []
        suite.expect(refused(engine.share(short) { _, _, _ in }), "a list of the wrong length is refused")

        // The same steps through the question itself, folder included.
        MainActor.assumeIsolated {
            let asker = Asker()
            defer { asker.clean() }
            _ = asker.file("trip/a.jpg")
            asker.gate.receive([asker.folder.appendingPathComponent("trip")])
            asker.gate.answer(asker.shown?.id ?? -1, share: true)
            suite.expect(asker.shared.count == 1 && asker.refusals.isEmpty, "an untouched folder passes the check: \(asker.refusals)")
        }
    }

    /// The item is swapped after it was compared with the approved one. The other file must never reach the server.
    static func swappedAfterCheck(_ suite: TestSuite) {
        let files = FileManager.default
        func link(_ url: URL, to other: URL) {
            try? files.removeItem(at: url)
            try? files.createSymbolicLink(at: url, withDestinationURL: other)
        }
        func approved(_ bench: Bench, _ url: URL, zip: Bool = false) -> LuskoShareRequest {
            var request = bench.request([url], zip: zip)
            request.identities = LuskoShareIdentity(url).map { [$0] } ?? []
            return request
        }

        // Just before the upload reads the file.
        for isFolder in [false, true] {
            let bench = Bench(), secret = bench.file("private/cat.jpg", "secret")
            let photo = bench.file("trip/cat.jpg", "holiday")
            let item = isFolder ? photo.deletingLastPathComponent() : photo
            let request = approved(bench, item)
            bench.cloud.onCopy = { link(photo, to: secret) }
            let result = bench.engine().share(request)
            suite.expect(bench.cloud.received == ["holiday"], "folder \(isFolder): the approved file went up: \(bench.cloud.received)")
            if case .success? = Optional(result) {} else { suite.expect(false, "folder \(isFolder): the share went through: \(result)") }
            suite.expect((try? files.destinationOfSymbolicLink(atPath: photo.path)) == secret.path, "the swap really happened")
        }

        // Between the comparison and the copy: `isCancelled` is asked right there.
        for isFolder in [false, true] {
            let bench = Bench(), secret = bench.file("private/cat.jpg", "secret")
            let photo = bench.file("trip/cat.jpg", "holiday")
            let item = isFolder ? photo.deletingLastPathComponent() : photo
            guard let agreed = LuskoShareIdentity(item) else { return suite.expect(false, "no identity") }
            var swapped = false
            let source = try? LuskoShareSource.make(
                [item], identities: [agreed], zip: false, provider: .drive, staging: bench.root.appendingPathComponent("staging"),
                strings: bench.request([]).strings) {
                if !swapped {
                    swapped = true
                    try? files.moveItem(at: item, to: bench.root.appendingPathComponent("aside"))
                    link(item, to: isFolder ? secret.deletingLastPathComponent() : secret)
                }
                return false
            }
            let texts = (source?.uploads ?? []).map { try? String(contentsOf: $0.local, encoding: .utf8) }
            suite.expect(swapped && texts == ["holiday"], "folder \(isFolder): what was opened is what is copied: \(texts)")
        }

        // Inside an approved folder a file became a link: left out and counted, not followed.
        let bench = Bench(), secret = bench.file("private/cat.jpg", "secret")
        let photo = bench.file("trip/cat.jpg", "holiday")
        _ = bench.file("trip/dog.jpg", "dog")
        let request = approved(bench, photo.deletingLastPathComponent())
        link(photo, to: secret)
        let outcome = try? bench.engine().share(request).get()
        suite.expect(bench.cloud.received == ["dog"] && outcome?.leftOut == 1,
                     "a link inside is left out: \(bench.cloud.received) \(String(describing: outcome?.leftOut))")
    }

    static func approvedCopyIsCleaned(_ suite: TestSuite) {
        let files = FileManager.default
        func left(_ bench: Bench) -> [String] {
            (try? files.subpathsOfDirectory(atPath: bench.root.appendingPathComponent("staging").path)) ?? []
        }
        for (way, zip) in [("sent", false), ("zipped", true), ("cancelled", false), ("failed", false)] {
            let bench = Bench(), engine = bench.engine()
            let locked = bench.file("trip/locked.txt", "locked"), inner = bench.file("trip/inner/note.txt", "note")
            let trip = locked.deletingLastPathComponent(), folder = inner.deletingLastPathComponent()
            try? files.setAttributes([.immutable: true], ofItemAtPath: locked.path)
            try? files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer {
                try? files.setAttributes([.immutable: false], ofItemAtPath: locked.path)
                try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            }
            var request = bench.request([trip], zip: zip)
            request.id = LuskoShareEngine.newToken()
            request.identities = LuskoShareIdentity(trip).map { [$0] } ?? []
            var during: [String] = []
            bench.cloud.copyHangs = way == "cancelled"
            bench.cloud.onCopy = {
                if during.isEmpty { during = left(bench) }
                if way == "cancelled" { engine.cancel(request.id!) }
            }
            if way == "failed" { bench.cloud.failing = [.publicLink] }
            let result = engine.share(request)
            if case .success = result {
                suite.expect(way == "sent" || way == "zipped", "\(way) went through")
            } else {
                suite.expect(way == "cancelled" || way == "failed", "\(way): \(result)")
            }
            suite.expect(during.contains { $0.hasSuffix("approved/0/trip/locked.txt") }, "\(way): a copy is what goes up: \(during)")
            suite.expect(left(bench).isEmpty, "\(way): nothing is left behind: \(left(bench))")
            suite.expect((try? String(contentsOf: locked, encoding: .utf8)) == "locked", "\(way): the original is untouched")
        }

        // The same promise for a zip made from the Shelf, which has no question.
        let bench = Bench(), locked = bench.file("locked.txt"), other = bench.file("other.txt")
        try? files.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? files.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        if case .failure(let error) = bench.engine().share(bench.request([locked, other], zip: true)) {
            suite.expect(false, "the zip is shared: \(error)")
        }
        suite.expect(left(bench).isEmpty, "a zip of a locked file is cleaned up: \(left(bench))")
    }

    static func paths(_ suite: TestSuite) {
        let token = String(repeating: "a1", count: 16)
        suite.expect(LuskoSharePath.folder(token: token, bucket: nil) == "Lusko Shared/" + token, "the share's own folder")
        suite.expect(LuskoSharePath.folder(token: token, bucket: "box") == "box/Lusko Shared/" + token, "inside the bucket")
        for bad in ["", "..", token + "/..", String(token.dropLast()), token.uppercased()] {
            suite.expect(LuskoSharePath.folder(token: bad, bucket: nil) == nil, "no folder for token \(bad)")
        }
        suite.expect(LuskoSharePath.folder(token: token, bucket: "../x") == nil, "no folder for a bad bucket")
        for bad in ["", "/a", "a/", "a//b", "../a", "a/../b", "a/.", "a\nb"] {
            suite.expect(!LuskoSharePath.isRelative(bad), "not a relative path: \(bad.debugDescription)")
        }
        let drive = LuskoCloudAccount(id: "d", label: "D", type: .drive, mountName: "D")
        suite.expect(LuskoSharePath.fs(account: drive).contains("use_trash=false"), "Drive deletes for good")
        let s3 = LuskoCloudAccount(id: "s", label: "S", type: .s3, mountName: "S")
        suite.expect(LuskoSharePath.fs(account: s3).contains("no_check_bucket=true"), "S3 never creates a bucket")

        let local = "http://127.0.0.1:1/s"
        suite.expect(LuskoShareLinkService.luskoIsLive, "lusko.io is live")
        suite.expect(LuskoShareLinkService.server(provider: .drive, configured: nil, luskoIsLive: false) == nil,
                     "no server while off")
        suite.expect(LuskoShareLinkService.server(provider: .drive, configured: "https://lusko.io/s",
                                                  luskoIsLive: false) == nil, "configuring lusko.io does not turn it on")
        suite.expect(LuskoShareLinkService.server(provider: .drive, configured: nil)?.absoluteString
                     == "https://lusko.io/s", "Drive asks lusko.io by default")
        suite.expect(LuskoShareLinkService.server(provider: .s3, configured: nil) == nil, "S3 does not by default")
        suite.expect(LuskoShareLinkService.server(provider: .s3, configured: nil, luskoIsLive: true) == nil,
                     "S3 never goes to lusko.io")
        suite.expect(LuskoShareLinkService.server(provider: .drive, configured: nil, luskoIsLive: true)?.absoluteString
                     == "https://lusko.io/s", "lusko.io once live")
        suite.expect(LuskoShareLinkService.server(provider: .s3, configured: local)?.absoluteString == local,
                     "S3 goes to a configured server")
        suite.expect(LuskoShareLinkService.server(provider: .drive, configured: "http://example.com/s") == nil,
                     "plain http only to this Mac")

        let original = "https://1drv.ms/t/s!AbC"
        let encoded = Data(original.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
        suite.expect(LuskoShareCloud.shareable("https://api.onedrive.com/v1.0/shares/u!\(encoded)/root/content") == original,
                     "a personal OneDrive link is the provider's own link")
    }

    static func guardVerdicts(_ suite: TestSuite) {
        let file = LuskoShareFile(path: "a.txt", size: 5, modified: 1000, remoteID: "one", remoteSize: 5,
                                  hashes: ["md5": "x"])
        func entry(_ path: String = "a.txt", size: Int64 = 5, id: String? = "one", md5: String? = "x",
                   modified: Double = 1000, directory: Bool = false) -> LuskoShareEntry {
            LuskoShareEntry(path: path, isDirectory: directory, size: size, modified: modified, id: id,
                            hashes: md5.map { ["md5": $0] } ?? [:])
        }
        func verdict(_ entries: [LuskoShareEntry], _ target: LuskoShareFile = file) -> LuskoShareGuard.Verdict {
            LuskoShareGuard.verdict(target, in: entries)
        }
        suite.expect(verdict([entry()]) == .delete, "the uploaded file")
        suite.expect(verdict([entry("b.txt")]) == .missing, "another name is not it")
        suite.expect(verdict([entry(id: "two")]) == .keep, "another cloud id")
        suite.expect(verdict([entry(id: nil)]) == .keep, "no id where one was recorded")
        suite.expect(verdict([entry(size: 6)]) == .keep, "another size")
        suite.expect(verdict([entry(md5: "y")]) == .keep, "another hash")
        suite.expect(verdict([entry(), entry(id: "two")]) == .keep, "two things with one name")
        suite.expect(verdict([entry(directory: true)]) == .keep, "a folder is never deleted as a file")
        var plain = file
        plain.remoteID = nil
        plain.hashes = nil
        suite.expect(verdict([entry(id: nil, md5: nil, modified: 1001)], plain) == .delete, "size and time")
        suite.expect(verdict([entry(id: nil, md5: nil, modified: 1010)], plain) == .keep, "another time")
        suite.expect(LuskoShareGuard.ownSubfolders([LuskoShareFile(path: "a/b/c", size: 1, modified: 0)]) == ["a/b", "a"],
                     "deepest folder first")
    }

    static func ledger(_ suite: TestSuite) {
        let bench = Bench()
        suite.expect(bench.engine().nextWake() == nil && !bench.ledger.exists, "reading creates nothing")
        var recordedBeforeUpload = false
        bench.cloud.onCopy = { recordedBeforeUpload = bench.ledger.records().first?.phase == .uploading }
        _ = bench.share(bench.engine(), [bench.file("a.txt")])
        suite.expect(recordedBeforeUpload, "the record is on disk before the first byte goes up")
        let mode = (try? FileManager.default.attributesOfItem(atPath: bench.ledger.path)[.posixPermissions]) as? Int
        suite.expect(mode == 0o600, "only its owner reads the ledger (it holds delete keys)")

        let blocked = Bench()
        try! FileManager.default.createDirectory(atPath: blocked.ledger.path, withIntermediateDirectories: true)
        let result = blocked.engine().share(blocked.request([blocked.file("a.txt")]))
        suite.expect(result == .failure(.ledger) && !blocked.cloud.calls.contains(.copyFile),
                     "no record, no upload (got \(result))")

        let newer = Bench()
        try! #"{"version":99,"shares":[]}"#.write(toFile: newer.ledger.path, atomically: true, encoding: .utf8)
        _ = newer.engine().share(newer.request([newer.file("a.txt")]))
        suite.expect(!newer.cloud.calls.contains(.copyFile)
                     && (try? String(contentsOfFile: newer.ledger.path, encoding: .utf8))?.contains("99") == true,
                     "a newer Lusko's ledger is left as it is")
    }

    static func damagedLedger(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        guard let record = bench.share(engine, [bench.file("a.txt")]) else { return suite.expect(false, "share") }
        bench.cloud.put("Holiday/a.txt", size: 5)
        let good = try! String(contentsOfFile: bench.ledger.path, encoding: .utf8)
        // Each edit tries to aim the delete at Holiday/a.txt.
        let edits: [(String, String)] = [
            ("\"\(record.id)\"", "\"..\\/Holiday\""),
            ("\"path\" : \"a.txt\"", "\"path\" : \"..\\/..\\/Holiday\\/a.txt\""),
            ("\"phase\" : \"ready\"", "\"phase\" : \"removing\", \"bucket\" : \"Holiday\""),
        ]
        for (from, to) in edits {
            let edited = good.replacingOccurrences(of: from, with: to)
            suite.expect(edited != good, "the edit \(to) applies")
            try! edited.write(toFile: bench.ledger.path, atomically: true, encoding: .utf8)
            bench.cloud.calls = []
            let relaunched = bench.engine()
            relaunched.processDue()
            _ = relaunched.stopSharing(record.id)
            suite.expect(bench.cloud.calls.isEmpty && bench.cloud.files.count == 2,
                         "an edited record is not acted on: \(to) (\(bench.cloud.calls))")
            try? bench.ledger.save(record)
            suite.expect((try? String(contentsOfFile: bench.ledger.path, encoding: .utf8))?.contains("Holiday") == true,
                         "and is kept in the file, verbatim")
        }
        try! "{ not json".write(toFile: bench.ledger.path, atomically: true, encoding: .utf8)
        suite.expect(bench.ledger.records().isEmpty, "a broken file yields no records")
        let aside = (try? FileManager.default.contentsOfDirectory(atPath: bench.root.path)) ?? []
        suite.expect(aside.contains { $0.hasPrefix("ledger.json.damaged-") }, "and is set aside, not overwritten")
    }

    static func shareAndStop(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        let source = bench.file("report.txt", "original")
        guard let record = bench.share(engine, [source]) else { return suite.expect(false, "share") }
        suite.expect(record.link == "https://drive.google.com/open?id=abc" && record.phase == .ready, "a link")
        suite.expect(bench.cloud.files.keys.sorted() == [bench.folder(record) + "/report.txt"], "one copy in its own folder")
        suite.expect(engine.stopSharing(record.id) == .stopped, "stopped")
        suite.expect(bench.cloud.files.isEmpty && !bench.cloud.folders.contains(bench.folder(record)), "copy and folder gone")
        suite.expect(bench.cloud.folders.contains("Lusko Shared"), "Lusko Shared itself is never removed")
        suite.expect(bench.ledger.records().isEmpty, "nothing left to remember")
        suite.expect((try? String(contentsOf: source, encoding: .utf8)) == "original", "the original is untouched")

        var readOnly = bench.accounts[0]
        readOnly.readOnly = true
        bench.accounts = [readOnly]
        suite.expect(engine.share(bench.request([source])) == .failure(.noAccount), "a read-only account cannot share")
    }

    static func leftAlone(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        bench.cloud.put("Holiday/photo.jpg", size: 9)
        let urls = [bench.file("a.txt"), bench.file("b.txt")]
        guard let record = bench.share(engine, urls) else { return suite.expect(false, "share") }
        let folder = bench.folder(record)
        bench.cloud.put(folder + "/theirs.txt", size: 3)
        bench.cloud.put(folder + "/b.txt", size: 50)        // replaced by someone
        let result = engine.stopSharing(record.id)
        suite.expect(result == .incomplete(shortLinkRemains: false, copyRemains: true, note: .changed), "says so: \(result)")
        suite.expect(bench.cloud.deleted == [folder + "/a.txt"], "only Lusko's own file is deleted: \(bench.cloud.deleted)")
        suite.expect(bench.cloud.files.keys.sorted() == ["Holiday/photo.jpg", folder + "/b.txt", folder + "/theirs.txt"],
                     "the rest stays")
        suite.expect(bench.ledger.record(record.id)?.phase == .attention, "kept in the list, not retried")
        engine.forget(record.id)
        suite.expect(bench.ledger.records().isEmpty && bench.cloud.files.count == 3, "forgetting touches nothing")

        guard let other = bench.share(engine, [bench.file("c.txt"), bench.file("d.txt")]) else { return suite.expect(false, "share") }
        bench.cloud.put(bench.folder(other) + "/theirs.txt", size: 3)
        let second = engine.stopSharing(other.id)
        suite.expect(second == .incomplete(shortLinkRemains: false, copyRemains: true, note: .otherFiles),
                     "a folder link with other files in it is reported: \(second)")
        suite.expect(bench.cloud.files[bench.folder(other) + "/theirs.txt"] != nil, "their file survives")

        guard let gone = bench.share(engine, [bench.file("e.txt")]) else { return suite.expect(false, "share") }
        bench.accounts[0].createdAt = "2026-05-05T00:00:00Z"    // removed and added again under the same id
        bench.cloud.calls = []
        _ = engine.stopSharing(gone.id)
        suite.expect(bench.ledger.record(gone.id)?.note == .accountGone && bench.cloud.calls.isEmpty,
                     "another account under the same id is not touched")
    }

    static func interrupted(_ suite: TestSuite) {
        let bench = Bench()
        let source = bench.file("big.bin")
        let engine = bench.engine()
        guard var record = bench.share(engine, [source]) else { return suite.expect(false, "share") }
        // What a crash mid-way leaves: the file is up, the record still says uploading, no cloud facts in it.
        record.phase = .uploading
        record.uploaded = false
        record.link = nil
        record.files[0].remoteID = nil
        record.files[0].remoteSize = nil
        try! bench.ledger.save(record)
        bench.cloud.calls = []
        bench.engine().processDue()
        suite.expect(bench.cloud.calls.first == .jobStopGroup, "a surviving upload is stopped first")
        suite.expect(bench.cloud.files.isEmpty, "the next launch removes the copy")
        suite.expect(bench.ledger.record(record.id)?.recheckAt != nil, "and will look once more")
        bench.cloud.put(bench.folder(record) + "/big.bin", size: 5, modified:
            ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: record.files[0].modified)))
        bench.engine().processDue()
        suite.expect(!bench.cloud.files.isEmpty, "not before its time")
        bench.clock += LuskoShareEngine.retryInterval + 1
        bench.engine().processDue()
        suite.expect(bench.cloud.files.isEmpty && bench.ledger.records().isEmpty, "a late arrival is removed too")
    }

    static func cancel(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        bench.cloud.copyHangs = true
        var request = bench.request([bench.file("a.txt")])
        request.id = LuskoShareEngine.newToken()
        bench.cloud.onCopy = { engine.cancel(request.id!) }
        suite.expect(engine.share(request) == .failure(.cancelled), "cancelled")
        suite.expect(bench.cloud.calls.contains(.jobStopGroup) && bench.cloud.files.isEmpty, "the upload is stopped")
        suite.expect(!bench.cloud.calls.contains(.publicLink), "no link is made")

        let quitting = Bench()
        let closing = quitting.engine()
        quitting.cloud.copyHangs = true
        quitting.cloud.onCopy = { closing.shutdown() }
        quitting.cloud.calls = []
        _ = closing.share(quitting.request([quitting.file("a.txt")]))
        suite.expect(quitting.ledger.records().first?.phase == .uploading && quitting.cloud.calls.last == .copyFile,
                     "quitting leaves the record and starts nothing more: \(quitting.cloud.calls)")
    }

    static func noAnswer(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        bench.cloud.copyHangs = true
        bench.cloud.onCopy = { bench.clock.addTimeInterval(121) }
        let result = engine.share(bench.request([bench.file("a.txt")]))
        suite.expect(result == .failure(.network), "a server that takes nothing is an error: \(result)")
        suite.expect(bench.cloud.calls.contains(.jobStopGroup) && !bench.cloud.calls.contains(.list),
                     "the upload is stopped, and the error does not wait for a clean-up: \(bench.cloud.calls)")
        suite.expect(bench.ledger.records().first?.phase == .removing && engine.nextWake() != nil,
                     "the clean-up is left for later")

        var upload = LuskoShareUpload(id: "a", name: "a.txt", accountLabel: "Drive", sent: 0, total: 5)
        upload.problem = LuskoShareStrings.english.error(.network)
        suite.expect(upload.stage == .failed("The cloud could not be reached. Check your connection."),
                     "the row says it failed and why")
        suite.expect(LuskoShareIcon.make(uploads: [upload], notice: nil, isDropping: false) == .problem,
                     "and the icon does not go on showing an upload")
        suite.expect(LuskoShareError.unreadable("Secret.txt").logName == "unreadable", "no file name in the log")
    }

    /// Some bytes go up, then nothing more.
    static func stalled(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        bench.cloud.copyHangs = true
        var polls = 0
        var stalledAt: Date?
        bench.cloud.sentBytes = {
            polls += 1
            if polls > 400 { engine.shutdown() }          // a stall that is never noticed ends the test, not the run
            if polls == 1 { return 0 }                      // before the job starts
            bench.clock.addTimeInterval(100)
            if polls <= 4 { return polls - 1 }              // 1, 2, 3 bytes, each within the limit
            stalledAt = stalledAt ?? bench.clock
            return 3
        }
        let result = engine.share(bench.request([bench.file("a.txt", "hello")]))
        suite.expect(result == .failure(.network), "an upload that stops part way is an error: \(result)")
        suite.expect(bench.cloud.calls.contains(.jobStopGroup), "and is stopped")
        let waited = stalledAt.map { bench.clock.timeIntervalSince($0) } ?? 0
        suite.expect(waited >= 500 && waited <= 700, "after the stall limit, counted from the last byte: \(waited) s")
    }

    static func retry(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        guard let record = bench.share(engine, [bench.file("a.txt")]) else { return suite.expect(false, "share") }
        bench.cloud.failing = [.deleteFile]
        let result = engine.stopSharing(record.id)
        suite.expect(result == .incomplete(shortLinkRemains: false, copyRemains: true, note: nil), "honest: \(result)")
        suite.expect(bench.ledger.record(record.id)?.phase == .removing && engine.nextWake() != nil, "to be retried")
        bench.cloud.failing = []
        bench.engine().processDue()
        suite.expect(bench.cloud.files.isEmpty && bench.ledger.records().isEmpty, "the retry finishes it")

        guard let second = bench.share(engine, [bench.file("b.txt")]) else { return suite.expect(false, "share") }
        bench.cloud.failing = [.deleteFile]
        _ = engine.stopSharing(second.id)
        suite.expect(bench.ledger.record(second.id)?.files.first?.deleted == true, "the intent to delete is kept")
        bench.cloud.files = [:]                             // it went through although the reply was lost
        bench.cloud.failing = []
        bench.engine().processDue()
        suite.expect(bench.ledger.records().isEmpty, "a delete whose reply was lost is not reported as a lost copy")
        guard let third = bench.share(engine, [bench.file("c.txt")]) else { return suite.expect(false, "share") }
        bench.cloud.failing = [.removeEmptyFolder]
        _ = engine.stopSharing(third.id)
        bench.cloud.failing = []
        bench.engine().processDue()
        suite.expect(bench.ledger.records().isEmpty, "a retry after the files went is not reported as a lost copy")
    }

    static func expiry(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        guard let record = bench.share(engine, [bench.file("a.txt")], expiry: .day) else { return suite.expect(false, "share") }
        suite.expect(record.expiresAt == 1_800_086_400, "one day from the share")
        suite.expect(engine.nextWake() == Date(timeIntervalSince1970: 1_800_086_400), "wakes then")
        bench.clock += 86_399
        engine.processDue()
        suite.expect(bench.cloud.files.count == 1, "not a second early")
        bench.clock += 2
        bench.engine().processDue()
        suite.expect(bench.cloud.files.isEmpty && bench.ledger.records().isEmpty, "an overdue share ends at next launch")

        guard let kept = bench.share(engine, [bench.file("b.txt")], expiry: .day) else { return suite.expect(false, "share") }
        let changed = try? engine.setExpiry(kept.id, .never).get()
        suite.expect(changed?.record.expiresAt == nil && changed?.linkChanged == false, "until stopped, same full link")
        bench.clock += 40 * 86_400
        engine.processDue()
        suite.expect(bench.cloud.files.count == 1, "it stays")
        _ = engine.setExpiry(kept.id, .week)
        bench.clock += 7 * 86_400 + 1
        engine.processDue()
        suite.expect(bench.cloud.files.isEmpty, "a week from the change")
    }

    static func linkFallback(_ suite: TestSuite) {
        let bench = Bench()
        bench.linkServer = "http://127.0.0.1:1/s"           // nothing listens there
        let engine = bench.engine()
        let outcome = try? engine.share(bench.request([bench.file("a.txt")])).get()
        suite.expect(outcome?.shortLinkFailed == true && outcome?.record.bestLink == "https://drive.google.com/open?id=abc",
                     "the share succeeds with the full link")
        suite.expect(outcome.map { engine.canShorten($0.record) } == true, "Get short link is offered")
        suite.expect(outcome.map { engine.makeShortLink($0.record.id) } == .failure(.shortLinkUnavailable), "and says why not")

        let server = URL(string: "https://lusko.io/s")!
        func parse(_ url: String, code: String = "abc2345") -> LuskoShortLink? {
            LuskoShareLinkClient.parse(Data(#"{"code":"\#(code)","shortUrl":"\#(url)","deleteKey":"k","expiresAt":null}"#.utf8),
                                       server: server)
        }
        suite.expect(parse("https://lusko.io/s/abc2345")?.code == "abc2345", "a good answer")
        for bad in ["https://evil.example/s/abc2345", "http://lusko.io/s/abc2345", "https://lusko.io/x/abc2345",
                    "https://lusko.io/s/other23", "https://a@lusko.io/s/abc2345"] {
            suite.expect(parse(bad) == nil, "refused: \(bad)")
        }
        suite.expect(parse("https://lusko.io/s/..", code: "..") == nil, "a code is letters and digits")
    }

    static func sources(_ suite: TestSuite) {
        let bench = Bench()
        let staging = bench.root.appendingPathComponent("staging/x")
        _ = bench.file("trip/one.txt")
        _ = bench.file("trip/deeper/two.txt")
        _ = bench.file("other/one.txt")
        let folder = bench.root.appendingPathComponent("trip")
        try! FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("escape"),
                                                    withDestinationURL: bench.file("secret.txt"))
        func make(_ urls: [URL], zip: Bool = false, _ provider: LuskoCloudProviderKind = .drive) -> LuskoShareSource? {
            try? LuskoShareSource.make(urls, zip: zip, provider: provider, staging: staging, strings: .english,
                                       isCancelled: { false })
        }
        let plain = make([folder])
        suite.expect(plain?.uploads.map(\.path).sorted() == ["trip/deeper/two.txt", "trip/one.txt"],
                     "a folder's files, and no symbolic links: \(plain?.uploads.map(\.path) ?? [])")
        suite.expect(plain?.isFolderLink == true && plain?.linkTarget == "trip", "one folder link")
        let two = make([bench.root.appendingPathComponent("trip/one.txt"), bench.root.appendingPathComponent("other/one.txt")])
        suite.expect(two?.uploads.map(\.path) == ["one.txt", "one 2.txt"], "same names do not collide")
        let zipped = make([folder], zip: true)
        suite.expect(zipped?.uploads.map(\.path) == ["trip.zip"] && zipped?.isFolderLink == false, "zip by choice")
        try? FileManager.default.removeItem(at: staging)
        let s3 = make([folder], .s3)
        suite.expect(s3?.uploads.map(\.path) == ["trip.zip"], "S3 always zips a folder")
        suite.expect(make([bench.root.appendingPathComponent("absent")]) == nil, "a missing file is refused")

        linksStayHome(suite)

        let shared = Bench()
        let engine = shared.engine()
        _ = shared.file("trip/one.txt")
        _ = shared.file("trip/deeper/two.txt")
        if let record = shared.share(engine, [shared.root.appendingPathComponent("trip")]) {
            suite.expect(engine.stopSharing(record.id) == .stopped && shared.cloud.files.isEmpty
                         && shared.cloud.folders == ["Lusko Shared"], "a nested share goes, folders deepest first")
        } else {
            suite.expect(false, "folder share")
        }
    }

    /// Lines marked new-api are dropped to run the rest against the code from before links were handled.
    static func linksStayHome(_ suite: TestSuite) {
        let bench = Bench(), manager = FileManager.default
        func link(_ path: String, to destination: String) {
            try! manager.createSymbolicLink(atPath: bench.root.appendingPathComponent(path).path,
                                            withDestinationPath: destination)
        }
        var run = 0
        func make(_ name: String, zip: Bool) -> (source: LuskoShareSource, staging: URL)? {
            run += 1
            let staging = bench.root.appendingPathComponent("staging/\(run)")
            let source = try? LuskoShareSource.make([bench.root.appendingPathComponent(name)], zip: zip,
                                                    provider: .drive, staging: staging, strings: .english,
                                                    isCancelled: { false })
            return source.map { ($0, staging) }
        }
        /// Every entry in the archive; a link reads "path -> destination".
        func unzipped(_ made: (source: LuskoShareSource, staging: URL)?) -> [String] {
            guard let archive = made?.source.uploads.first?.local, archive.pathExtension == "zip" else { return [] }
            let out = bench.root.appendingPathComponent("unzipped/\(run)")
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", archive.path, out.path]
            guard (try? ditto.run()) != nil else { return [] }
            ditto.waitUntilExit()
            return (manager.enumerator(atPath: out.path)?.allObjects as? [String] ?? []).map { path in
                let destination = try? manager.destinationOfSymbolicLink(atPath: out.appendingPathComponent(path).path)
                return destination.map { path + " -> " + $0 } ?? path
            }.sorted()
        }

        _ = bench.file("outside/secret.txt", "secret")
        _ = bench.file("trip/one.txt")
        link("trip/escape", to: bench.root.appendingPathComponent("outside/secret.txt").path)
        link("trip/escape-folder", to: "../outside")
        link("trip/alias.txt", to: "one.txt")
        let zipped = make("trip", zip: true)
        suite.expect(unzipped(zipped) == ["trip", "trip/one.txt"], "no link goes into a zip: \(unzipped(zipped))")
        suite.expect(zipped?.source.leftOut == 3, "zip says what it left") // new-api
        suite.expect(make("trip", zip: false)?.source.leftOut == 3, "so does a folder upload") // new-api

        _ = bench.file("Tool.app/Contents/MacOS/tool")
        link("Tool.app/Contents/Current", to: "MacOS")
        link("Tool.app/Contents/absolute", to: bench.root.appendingPathComponent("Tool.app/Contents/MacOS").path)
        link("Tool.app/Contents/out", to: "../../outside/secret.txt")
        link("Tool.app/Contents/back-in", to: "../../Tool.app/Contents/MacOS")
        link("Tool.app/Contents/hop", to: "MacOS/hop")
        link("Tool.app/Contents/MacOS/hop", to: bench.root.appendingPathComponent("outside/secret.txt").path)
        let kept = ["Tool.app", "Tool.app/Contents", "Tool.app/Contents/Current -> MacOS",
                    "Tool.app/Contents/MacOS", "Tool.app/Contents/MacOS/tool"]
        let app = make("Tool.app", zip: false)
        suite.expect(unzipped(app) == kept, "an app keeps only its own links: \(unzipped(app))")
        suite.expect(app?.source.leftOut == 5, "an app's stray links are counted") // new-api

        try! manager.createDirectory(at: bench.root.appendingPathComponent("box"), withIntermediateDirectories: true)
        try! manager.copyItem(at: bench.root.appendingPathComponent("Tool.app"),
                              to: bench.root.appendingPathComponent("box/Tool.app"))
        let box = make("box", zip: false)
        suite.expect(unzipped(box) == ["box"] + kept.map { "box/" + $0 }, "an app inside a folder stays whole")

        try! manager.createDirectory(at: bench.root.appendingPathComponent("links-only"), withIntermediateDirectories: true)
        link("links-only/escape", to: "../outside")
        suite.expect(make("links-only", zip: true) == nil, "nothing but links is nothing to share")

        let engine = bench.engine()
        let outcome = try? engine.share(bench.request([bench.root.appendingPathComponent("trip")])).get()
        suite.expect(outcome != nil && bench.cloud.files.count == 1, "only the real file is uploaded")
        suite.expect(outcome?.leftOut == 3, "the engine passes it on") // new-api
    }

    /// The file is deleted for good, because a trashed one can stay reachable by its link. Its empty folder goes to the
    /// trash, so a file someone adds to it at the last moment can be put back.
    static func emptyFolder(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        guard let record = bench.share(engine, [bench.file("a.txt")]) else { return suite.expect(false, "share") }
        suite.expect(engine.stopSharing(record.id) == .stopped, "stopped")
        suite.expect(bench.cloud.remotes[.deleteFile]?.contains("use_trash=false") == true, "Drive deletes the file for good")
        suite.expect(bench.cloud.remotes[.removeEmptyFolder]?.contains("use_trash=true") == true
                        && bench.cloud.remotes[.removeEmptyFolder]?.contains("use_trash=false") == false,
                     "Drive trashes the empty folder: \(bench.cloud.remotes[.removeEmptyFolder] ?? "-")")
        let storage = LuskoCloudAccount(id: "s3", label: "S3", type: .s3, mountName: "S3")
        suite.expect(LuskoSharePath.folderFs(account: storage) == LuskoSharePath.fs(account: storage), "nothing else changes")
    }

    static func s3Expiry(_ suite: TestSuite) {
        suite.expect(LuskoShareExpiry.choices(for: .s3) == [.day, .week], "S3 links last 7 days at most, so no more is offered")
        suite.expect(LuskoShareExpiry.choices(for: .dropbox) == [.day, .week, .month, .never], "the others can last")
        let bench = Bench()
        var storage = LuskoCloudAccount(id: "s3", label: "S3", type: .s3, mountName: "S3")
        storage.createdAt = "2026-01-01T00:00:00Z"
        bench.accounts.append(storage)
        let engine = bench.engine()
        var request = bench.request([bench.file("a.txt")], expiry: .never)
        request.accountID = "s3"
        request.bucket = "box"
        guard let record = try? engine.share(request).get().record else { return suite.expect(false, "share") }
        suite.expect(record.expiresAt == 1_800_604_800 && bench.cloud.linkLifetime == "604800s",
                     "asked to last for ever, it ends with its link: \(String(describing: record.expiresAt))")
        bench.clock += 86_400
        let later = try? engine.setExpiry(record.id, .month).get()
        suite.expect(later?.record.expiresAt == 1_800_691_200 && later?.record.linkExpiresAt == 1_800_691_200,
                     "a later end signs a new link, for a week at most")
        let sooner = try? engine.setExpiry(record.id, .day).get()
        suite.expect(sooner?.record.expiresAt == 1_800_172_800 && sooner?.linkChanged == false, "a sooner end keeps the link")
    }

    /// A short link carries its own end. One that ends before the share does must not be handed out.
    static func shortLinkEnds(_ suite: TestSuite) {
        let bench = Bench()
        let engine = bench.engine()
        guard var record = bench.share(engine, [bench.file("a.txt")], expiry: .day) else { return suite.expect(false, "share") }
        record.shortLinks = [LuskoShortLink(url: "https://lusko.io/s/abc2345", code: "abc2345", deleteKey: "k",
                                            server: "https://lusko.io/s", expiresAt: record.expiresAt)]
        suite.expect(record.bestLink == "https://lusko.io/s/abc2345", "the short link is the one to copy")
        try? bench.ledger.save(record)
        // No service answers now, so the later end cannot get a new short link.
        let later = try? engine.setExpiry(record.id, .week).get()
        suite.expect(later?.linkChanged == true && later?.record.bestLink == record.link, "the full link takes over, and says so")
        suite.expect(later?.record.shortLinks.count == 1, "the old short link is still known, so Stop sharing removes it")
        record.shortLinks[0].expiresAt = nil
        suite.expect(record.bestLink == "https://lusko.io/s/abc2345", "one without an end lasts")
        let old = #"{"url":"u","code":"c","deleteKey":"k","server":"s"}"#
        suite.expect((try? JSONDecoder().decode(LuskoShortLink.self, from: Data(old.utf8))) != nil, "an older list still reads")
    }

    static func shortLinksOff(_ suite: TestSuite) {
        let bench = Bench()
        bench.linkServer = "http://127.0.0.1:1/s"
        bench.wantsShortLinks = false
        let engine = bench.engine()
        let outcome = try? engine.share(bench.request([bench.file("a.txt")])).get()
        suite.expect(outcome != nil && outcome?.shortLinkFailed == false, "switched off, the service is not asked")
        suite.expect(outcome.map { engine.canShorten($0.record) } == false, "and not offered")
    }

    static func display(_ suite: TestSuite) {
        func upload(_ sent: Int64, _ total: Int64) -> LuskoShareUpload {
            LuskoShareUpload(id: "\(sent)-\(total)", name: "a", accountLabel: "b", sent: sent, total: total)
        }
        suite.expect(upload(0, 0).stage == .preparing && upload(5, 10).stage == .sending(0.5) && upload(10, 10).stage == .linking,
                     "an upload's stages")
        func icon(_ uploads: [LuskoShareUpload], _ notice: LuskoShareNotice.Tone? = nil, dropping: Bool = false) -> LuskoShareIcon {
            .make(uploads: uploads, notice: notice, isDropping: dropping)
        }
        suite.expect(icon([]) == .idle && icon([], .done) == .idle && icon([], .copied) == .copied && icon([], .problem) == .problem,
                     "the icon says what happened")
        suite.expect(icon([upload(5, 10)], .copied) == .uploading(step: 12) && icon([upload(0, 0)]) == .uploading(step: nil),
                     "and an upload comes first")
        suite.expect(icon([upload(10, 10), upload(0, 30)]) == .uploading(step: 6), "two uploads are one ring")
        suite.expect(icon([upload(5, 10)], .problem, dropping: true) == .dropping, "files held over it win")

        let drive = LuskoShareAccount(id: "d", label: "D", provider: .drive, providerName: "Google Drive", bucket: nil)
        let storage = LuskoShareAccount(id: "s", label: "S", provider: .s3, providerName: "S3", bucket: nil)
        func setup(_ canRun: Bool, _ isOn: Bool, _ configured: Int, _ chosen: LuskoShareAccount?) -> LuskoShareSetup {
            .make(canRun: canRun, cloudMountIsOn: isOn, configured: configured, chosen: chosen)
        }
        suite.expect(setup(false, true, 1, drive) == .cannotRun && setup(true, false, 0, nil) == .cloudMountOff
                        && setup(true, true, 0, nil) == .noAccount && setup(true, true, 2, nil) == .noneCanShare
                        && setup(true, true, 1, storage) == .chooseBucket && setup(true, true, 1, drive) == .ready,
                     "what is missing before sharing")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func left(_ seconds: Double) -> LuskoShareTimeLeft? { .make(until: now.addingTimeInterval(seconds), now: now) }
        suite.expect(left(0) == nil && left(20) == .minutes(1) && left(59 * 60) == .minutes(59) && left(3600) == .hours(1)
                        && left(23 * 3600) == .hours(23) && left(86_400) == .days(1) && left(7 * 86_400 - 60) == .days(7),
                     "how long is left, in one unit")
    }

    static func placement(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.share.placement"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(!LuskoShareFilesPlacement.placeOnFirstInstall(isInstalled: false, in: defaults, persistentDomain: name),
                     "not installed, no icon")
        suite.expect(LuskoShareFilesPlacement.placeOnFirstInstall(isInstalled: true, in: defaults, persistentDomain: name)
                        && LuskoMenuPlacement.mode(for: "shareFiles", in: defaults) == .ownIcon, "the first install places the icon")
        LuskoMenuPlacement.set(.off, for: "shareFiles", in: defaults, persistentDomain: name)
        suite.expect(!LuskoShareFilesPlacement.placeOnFirstInstall(isInstalled: true, in: defaults, persistentDomain: name)
                        && LuskoMenuPlacement.mode(for: "shareFiles", in: defaults) == .off, "turned off, it stays off")
    }

    static func strings(_ suite: TestSuite) {
        let german = LuskoShareStrings(language: .de), english = LuskoShareStrings.english
        let errors: [LuskoShareError] = [.noAccount, .chooseBucket, .nothingToShare, .unreadable("x"), .tooManyFiles, .changedWhileAsking,
                                         .ledger, .helper, .signIn, .network, .storageFull, .busy, .denied, .noLink,
                                         .failed, .cancelled, .notFound, .shortLinkUnavailable]
        for error in errors { suite.expect(german.error(error) != english.error(error), "German for \(error)") }
        for note: LuskoShareNote in [.changed, .missing, .otherFiles, .accountGone] {
            suite.expect(german.note(note) != english.note(note), "German for \(note)")
        }
        suite.expect(german.leftOut(2) != english.leftOut(2) && english.leftOut(2).contains("2"), "left out") // new-api
        suite.expect(german.title != english.title && german.summary != english.summary, "German name")
        for provider: LuskoCloudProviderKind in [.drive, .dropbox, .onedrive, .s3] {
            suite.expect(german.stopDetail(provider) != english.stopDetail(provider), "German for stopping on \(provider)")
        }
        // Dropbox and OneDrive keep what is deleted, and the person is told before stopping.
        suite.expect(english.stopDetail(.dropbox).contains("restore") && english.stopDetail(.onedrive).contains("recycle bin")
                        && !english.stopDetail(.drive).contains("restore"), "where a stopped copy can still be restored")
        for setup: LuskoShareSetup in [.cannotRun, .cloudMountOff, .noAccount, .noneCanShare, .chooseBucket] {
            suite.expect(german.setupTitle(setup) != english.setupTitle(setup)
                            && german.setupDetail(setup) != english.setupDetail(setup), "German for \(setup)")
        }
        for expiry in LuskoShareExpiry.allCases {
            suite.expect(german.expiry(expiry) != english.expiry(expiry) && german.newExpiry(expiry) != english.newExpiry(expiry),
                         "German for \(expiry)")
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        suite.expect(english.timeLeft(now.addingTimeInterval(6 * 86_400), now: now) == "Ends in 6 days"
                        && german.timeLeft(now.addingTimeInterval(86_400), now: now) == "Endet in 1 Tag"
                        && english.timeLeft(nil, now: now) == "Until you stop it", "how long is left")
    }
}
