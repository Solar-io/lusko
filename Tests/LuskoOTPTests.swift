// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes, Track A (docs/lusko/WPO-OTP.md §10.1): the codes, base32, the store's shape, the order file, the
// lock, the session, the pasteboard, the backup and the clipboard-history rule.
// `./build.sh --test-suite=lusko-otp`. Every expected value is written out by hand (the RFC tables), never computed
// by the code under test. Parser and import cases belong to Track C.

import AppKit
import Foundation
import Security

enum LuskoOTPTests {
    static func run(_ suite: TestSuite) {
        rfc6238(suite)
        rfc4226(suite)
        otherPeriodsAndDisplay(suite)
        base32(suite)
        storeShape(suite)
        keychainSpec(suite)
        orderFile(suite)
        backup(suite)
        lockPolicy(suite)
        // The session is main-actor isolated, and its async methods are awaited on the main thread (see `blocking`).
        precondition(Thread.isMainThread)
        MainActor.assumeIsolated {
            session(suite)
            sessionRunsOnMainThread(suite)
            guardedActions(suite)
            failOpenRegressions(suite)
        }
        pasteboardPlan(suite)
        pasteboardEngine(suite)
        pasteboardWrite(suite)
        historyRule(suite)
    }

    // MARK: Fixtures

    private static let seed1 = Data("12345678901234567890".utf8)
    private static let seed256 = Data("12345678901234567890123456789012".utf8)
    private static let seed512 = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)
    private static let seed1Base32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    private static func secret(_ data: Data = seed1) -> LuskoOTPSecret { LuskoOTPSecret(bytes: data) }
    private static func draft(_ issuer: String = "Example", _ name: String = "alice@example.com",
                              seed: Data = seed1) -> LuskoOTPDraft {
        LuskoOTPDraft(issuer: issuer, accountName: name, parameters: .default, secret: secret(seed))
    }

    private static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-otp-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// UserDefaults is not Sendable; the tests use it from one place at a time.
    private struct Unsafe<T>: @unchecked Sendable { let value: T }

    /// Records which callbacks ran off the main thread.
    private final class ThreadLog: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var names: [String] = []
        private(set) var offMain: [String] = []
        func note(_ name: String) {
            lock.lock(); defer { lock.unlock() }
            names.append(name)
            if !Thread.isMainThread { offMain.append(name) }
        }
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
        init() {}
    }

    /// Runs an async body on the main actor and waits for it by running the main run loop, so the body's awaits resume
    /// on the main thread, as in the app. (Blocking the main thread on a semaphore would deadlock them.)
    @MainActor private static func blocking<T>(_ body: @escaping @MainActor () async -> T) -> T {
        let box = Box<T>()
        Task { @MainActor in box.value = await body() }
        let limit = Date(timeIntervalSinceNow: 10)
        while box.value == nil, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) }
        return box.value!
    }

    // MARK: RFC vectors

    private static func rfc6238(_ suite: TestSuite) {
        // RFC 6238 Appendix B, 8 digits, 30 s. Each row: time, SHA1, SHA256, SHA512.
        let table: [(UInt64, String, String, String)] = [
            (59, "94287082", "46119246", "90693936"),
            (1_111_111_109, "07081804", "68084774", "25091201"),
            (1_111_111_111, "14050471", "67062674", "99943326"),
            (1_234_567_890, "89005924", "91819424", "93441116"),
            (2_000_000_000, "69279037", "90698825", "38618901"),
            (20_000_000_000, "65353130", "77737706", "47863826"),
        ]
        var matched = 0
        for (time, sha1, sha256, sha512) in table {
            let date = Date(timeIntervalSince1970: TimeInterval(time))
            for (algorithm, seed, expected) in [(LuskoOTPAlgorithm.sha1, seed1, sha1),
                                                (.sha256, seed256, sha256), (.sha512, seed512, sha512)] {
                let parameters = LuskoOTPParameters(algorithm: algorithm, digits: 8, period: 30)
                let code = LuskoOTPCode.totp(secret: secret(seed), parameters: parameters, at: date)
                suite.expect(code == expected, "RFC 6238 appendix B: \(algorithm) at \(time) gave \(code), wanted \(expected)")
                if code == expected { matched += 1 }
            }
        }
        suite.expect(matched == 18, "RFC 6238 appendix B: all 18 values match, got \(matched)")
        // A seed mismatch must fail: the 20-byte seed with SHA256 at t=59 is 32247374, not the table's 46119246.
        let wrongSeed = LuskoOTPCode.totp(secret: secret(seed1), parameters: .init(algorithm: .sha256, digits: 8, period: 30),
                                          at: Date(timeIntervalSince1970: 59))
        suite.expect(wrongSeed == "32247374" && wrongSeed != "46119246", "RFC 6238 appendix B: the wrong seed gives its own code")
    }

    private static func rfc4226(_ suite: TestSuite) {
        let expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"]
        let got = (0..<10).map { LuskoOTPCode.hotp(secret: seed1, counter: UInt64($0), algorithm: .sha1, digits: 6) }
        suite.expect(got == expected, "RFC 4226 appendix D: counters 0-9 gave \(got)")
        // A counter past 32 bits uses all eight bytes, big-endian: the RFC 6238 value at t=20000000000 depends on it.
        suite.expect(LuskoOTPCode.hotp(secret: seed1, counter: 20_000_000_000 / 30, algorithm: .sha1, digits: 8) == "65353130",
                     "RFC 4226: a counter over 32 bits is 8 bytes big-endian")
    }

    private static func otherPeriodsAndDisplay(_ suite: TestSuite) {
        let sixty = LuskoOTPParameters(algorithm: .sha1, digits: 6, period: 60)
        suite.expect(LuskoOTPCode.totp(secret: secret(), parameters: sixty, at: Date(timeIntervalSince1970: 59)) == "755224",
                     "totp: a 60 s period at t=59 is counter 0")
        suite.expect(LuskoOTPCode.totp(secret: secret(), parameters: sixty, at: Date(timeIntervalSince1970: 1_111_111_109)) == "360094",
                     "totp: a 60 s period at t=1111111109")
        let thirty = LuskoOTPParameters.default
        func left(_ seconds: TimeInterval, _ parameters: LuskoOTPParameters = thirty) -> Int {
            LuskoOTPCode.remaining(parameters: parameters, at: Date(timeIntervalSince1970: seconds))
        }
        suite.expect(left(0) == 30 && left(1) == 29 && left(29) == 1 && left(30) == 30 && left(59) == 1,
                     "totp: time left runs 30 down to 1 and starts over on the boundary")
        suite.expect(left(61, sixty) == 59 && left(60, sixty) == 60, "totp: time left for a 60 s period")
        suite.expect(LuskoOTPCode.grouped("123456") == "123 456" && LuskoOTPCode.grouped("12345678") == "1234 5678",
                     "display: 3+3 for six digits and 4+4 for eight")
        suite.expect(LuskoOTPCode.totp(secret: secret(), parameters: thirty, at: Date(timeIntervalSince1970: -5))
                        == LuskoOTPCode.totp(secret: secret(), parameters: thirty, at: Date(timeIntervalSince1970: 0)),
                     "totp: a date before 1970 counts as 0 instead of trapping")
        // A leading zero is kept: t=1111111109 SHA1 is 07081804.
        suite.expect(LuskoOTPCode.totp(secret: secret(), parameters: .init(algorithm: .sha1, digits: 8, period: 30),
                                       at: Date(timeIntervalSince1970: 1_111_111_109)).count == 8,
                     "totp: codes are zero-padded to the digit count")
    }

    // MARK: Base32

    private static func base32(_ suite: TestSuite) {
        let vectors = [("f", "MY======"), ("fo", "MZXQ===="), ("foo", "MZXW6==="), ("foob", "MZXW6YQ="),
                       ("fooba", "MZXW6YTB"), ("foobar", "MZXW6YTBOI======")]
        for (plain, encoded) in vectors {
            suite.expect(LuskoOTPBase32.encode(Data(plain.utf8)) == encoded, "base32 encodes \(plain)")
            suite.expect(LuskoOTPBase32.decode(encoded) == Data(plain.utf8), "base32 decodes \(encoded)")
            suite.expect(LuskoOTPBase32.decode(encoded.replacingOccurrences(of: "=", with: "")) == Data(plain.utf8),
                         "base32 decodes \(plain) without padding")
        }
        suite.expect(LuskoOTPBase32.decode(seed1Base32) == seed1, "base32 decodes the RFC seed")
        suite.expect(LuskoOTPBase32.decode("gezd gnbv gy3t qojq gezd gnbv gy3t qojq") == seed1
                        && LuskoOTPBase32.decode("gezd-gnbv-gy3t-qojq-gezd-gnbv-gy3t-qojq") == seed1,
                     "base32 accepts lowercase and spaces")
        suite.expect(LuskoOTPBase32.decode("MZXW6!==") == nil && LuskoOTPBase32.decode("MZXW1===") == nil
                        && LuskoOTPBase32.decode("MZXW0===") == nil && LuskoOTPBase32.decode("MZXW8===") == nil,
                     "base32 refuses characters outside the alphabet (0, 1, 8 and punctuation)")
        suite.expect(LuskoOTPBase32.decode("MZ=XW6YT") == nil, "base32 refuses padding in the middle")
        suite.expect(LuskoOTPBase32.decode("M") == nil && LuskoOTPBase32.decode("MZX") == nil && LuskoOTPBase32.decode("MZXW6Y") == nil,
                     "base32 refuses a length no byte count makes")
        suite.expect(LuskoOTPBase32.decode("é") == nil, "base32 refuses non-ASCII")
        suite.expect(LuskoOTPBase32.decode("") == Data(), "base32 of nothing is no bytes")
        let roundTrip = Data((0..<40).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
        suite.expect(LuskoOTPBase32.decode(LuskoOTPBase32.encode(roundTrip)) == roundTrip, "base32 round trip")

        // Key length: 10 to 128 bytes.
        func result(_ bytes: Int) -> Result<LuskoOTPSecret, LuskoOTPImportError> {
            LuskoOTPBase32.secret(from: LuskoOTPBase32.encode(Data(repeating: 0x41, count: bytes)))
        }
        suite.expect(result(9) == .failure(.secretLength), "base32 key below 10 bytes is refused")
        suite.expect((try? result(10).get()) != nil && (try? result(128).get()) != nil, "base32 key of 10 and of 128 bytes is accepted")
        suite.expect(result(129) == .failure(.secretLength), "base32 key above 128 bytes is refused")
        suite.expect(LuskoOTPBase32.secret(from: "not base32 !") == .failure(.badSecret), "typed text that is not base32 is a bad secret")
    }

    // MARK: Store

    private static func storeShape(_ suite: TestSuite) {
        let store = LuskoMemoryOTPStore()
        let one = try? store.add(draft("A", "a"))
        let two = try? store.add(draft("B", "b"))
        suite.expect(one != nil && two != nil, "store: two accounts added")
        let listed = (try? store.list()) ?? []
        suite.expect(listed.count == 2 && store.secretReads == 0, "store: list() performs zero secret reads")
        if let one {
            suite.expect((try? store.secret(for: one.id))?.bytes == seed1 && store.secretReads == 1, "store: secret(for:) returns the bytes")
            var edited = one
            edited.issuer = "Renamed"
            edited.parameters = .init(algorithm: .sha256, digits: 8, period: 60)
            try? store.update(edited)
            suite.expect((try? store.list())?.first?.issuer == "Renamed", "store: update changes the attributes")
            suite.expect((try? store.secret(for: one.id))?.bytes == seed1, "store: update cannot change the secret")
            suite.expect((try? store.delete(id: one.id)) != nil && (try? store.secret(for: one.id)) == nil, "store: delete removes the key too")
        }
        suite.expect((try? store.add(LuskoOTPDraft(issuer: "x", accountName: "y", parameters: .init(algorithm: .sha1, digits: 7, period: 30),
                                                    secret: secret()))) == nil, "store: 7 digits is refused")
        suite.expect((try? store.add(draft(seed: Data(count: 9)))) == nil, "store: a 9-byte key is refused")
    }

    /// The pure half of the real Keychain store: the item it builds and the attributes it reads back.
    private static func keychainSpec(_ suite: TestSuite) {
        suite.expect(LuskoOTPKeychainSpec.releaseService == "cloud.noet.lusko.otp"
                        && LuskoOTPKeychainSpec.developerService == "cloud.noet.lusko.dev.otp"
                        && LuskoOTPKeychainSpec.testService == "cloud.noet.lusko.test.otp",
                     "keychain: the service names are exact")
        suite.expect(LuskoOTPKeychainSpec.service(developerBuild: true) == "cloud.noet.lusko.dev.otp"
                        && LuskoOTPKeychainSpec.service(developerBuild: false) == "cloud.noet.lusko.otp",
                     "keychain: a developer build has its own service")
        let account = LuskoOTPAccount(id: "11111111-2222-3333-4444-555555555555", issuer: "Example", accountName: "alice@example.com",
                                      parameters: .init(algorithm: .sha256, digits: 8, period: 60),
                                      createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let item = LuskoOTPKeychainSpec.newItem(service: "svc", account: account, secret: secret())
        suite.expect(item[kSecAttrAccount as String] as? String == account.id
                        && item[kSecAttrService as String] as? String == "svc"
                        && item[kSecAttrLabel as String] as? String == "Lusko — one-time code"
                        && item[kSecClass as String] as? String == kSecClassGenericPassword as String,
                     "keychain: a generic password named by the account UUID")
        suite.expect((item[kSecAttrSynchronizable as String] as? Bool) == false, "keychain: the item does not sync")
        suite.expect(item[kSecValueData as String] as? Data == seed1, "keychain: the data is the raw key bytes")
        // metadata holds no secret: nothing but kSecValueData carries the key, in bytes, base32 or hex.
        let hex = seed1.map { String(format: "%02x", $0) }.joined()
        var leaks = 0
        for (key, value) in item where key != kSecValueData as String {
            let bytes: Data
            switch value {
            case let data as Data: bytes = data
            case let text as String: bytes = Data(text.utf8)
            default: continue
            }
            let text = String(decoding: bytes, as: UTF8.self)
            if bytes.range(of: seed1) != nil || text.contains(seed1Base32) || text.lowercased().contains(hex) { leaks += 1 }
        }
        suite.expect(leaks == 0, "metadata holds no secret: the generic blob and every other attribute are clean")
        let generic = String(decoding: (item[kSecAttrGeneric as String] as? Data) ?? Data(), as: UTF8.self)
        suite.expect(generic == #"{"account":"alice@example.com","alg":"sha256","created":1700000000,"digits":8,"issuer":"Example","period":60,"v":1}"#,
                     "keychain: the generic blob is the documented JSON, got \(generic)")

        let round = LuskoOTPKeychainSpec.account(id: account.id, generic: item[kSecAttrGeneric as String] as? Data, itemCreated: nil)
        suite.expect(round == account, "keychain: attributes round-trip")
        let list = LuskoOTPKeychainSpec.listQuery(service: "svc")
        suite.expect(list[kSecReturnData as String] == nil && (list[kSecReturnAttributes as String] as? Bool) == true
                        && list[kSecAttrAccount as String] == nil && (list[kSecMatchLimit as String] as? String) == (kSecMatchLimitAll as String),
                     "keychain: list asks for attributes of all items and never for data")

        let created = Date(timeIntervalSince1970: 1_650_000_000)
        for broken in [nil, Data(), Data("not json".utf8), Data(#"{"v":2,"issuer":"x","account":"y","alg":"sha1","digits":6,"period":30,"created":1}"#.utf8),
                       Data(#"{"v":1,"issuer":"x","account":"y","alg":"md5","digits":6,"period":30,"created":1}"#.utf8),
                       Data(#"{"v":1,"issuer":"x","account":"y","alg":"sha1","digits":7,"period":30,"created":1}"#.utf8)] {
            let shown = LuskoOTPKeychainSpec.account(id: "id", generic: broken, itemCreated: created)
            suite.expect(shown.issuer == LuskoOTPAccount.unnamed && shown.parameters == .default && shown.id == "id" && shown.createdAt == created,
                         "keychain: an unreadable blob is listed as Unnamed account with defaults, not hidden")
        }
        suite.expect(LuskoOTPKeychainSpec.isDenial(errSecUserCanceled) && LuskoOTPKeychainSpec.isDenial(errSecAuthFailed)
                        && !LuskoOTPKeychainSpec.isDenial(errSecItemNotFound), "keychain: a refusal is a denial, not-found is not")
    }

    // MARK: Order

    private static func orderFile(_ suite: TestSuite) {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = LuskoOTPOrderFile(url: directory.appendingPathComponent("OTP/order.json"))
        suite.expect(file.load().isEmpty, "order: no file is an empty order")
        try? file.save(["b", "a", "b"])
        suite.expect(file.load() == ["b", "a"], "order: saved and read back, a repeat counted once")
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.path)
        suite.expect((attributes?[.posixPermissions] as? Int) == 0o600, "order: the file is private to the user")

        func account(_ id: String, _ created: TimeInterval) -> LuskoOTPAccount {
            LuskoOTPAccount(id: id, issuer: id, accountName: "", parameters: .default, createdAt: Date(timeIntervalSince1970: created))
        }
        let accounts = [account("a", 30), account("b", 20), account("c", 10), account("d", 40)]
        suite.expect(LuskoOTPOrder.merge(order: ["b", "ghost", "a", "b"], accounts: accounts).map(\.id) == ["b", "a", "c", "d"],
                     "order: unknown ids dropped, listed ones first, the rest by creation date")
        suite.expect(LuskoOTPOrder.merge(order: [], accounts: accounts).map(\.id) == ["c", "b", "a", "d"], "order: no order means creation order")
        suite.expect(LuskoOTPOrder.moved(["a", "b", "c"], from: 0, to: 3) == ["b", "c", "a"]
                        && LuskoOTPOrder.moved(["a", "b", "c"], from: 2, to: 0) == ["c", "a", "b"],
                     "order: a drag move")

        // A file that cannot be read is renamed, the order is empty, and a later save writes a fresh file.
        try? Data("{ not a list".utf8).write(to: file.url)
        suite.expect(file.load().isEmpty && !FileManager.default.fileExists(atPath: file.url.path)
                        && FileManager.default.fileExists(atPath: file.corruptURL.path), "order: a corrupt file is renamed to .corrupt")
        try? file.save(["x"])
        suite.expect(file.load() == ["x"] && FileManager.default.fileExists(atPath: file.corruptURL.path), "order: the next save writes a new file")
    }

    // MARK: Backup

    private static func backup(_ suite: TestSuite) {
        let lock = LuskoOTPDefaults.requireUnlockKey
        let window = LuskoOTPDefaults.lockWindowKey
        let store = LuskoMemoryOTPStore()
        _ = try? store.add(draft("Secret Issuer", "private-name@example.com"))
        suite.expect(!SettingsBackupSupport.exportKeys().contains(lock) && !SettingsBackupSupport.exportKeys().contains(window),
                     "backup never carries the OTP lock: upstream's export list")
        suite.expect(!LuskoSettingsBundle.includesDefaultsKey(lock) && !LuskoSettingsBundle.includesDefaultsKey(window),
                     "backup never carries the OTP lock: Lusko's export and import filter")
        let exported = LuskoSettingsBundle.exportedDefaults(from: [lock: false, window: 15, LuskoOTPDefaults.ownIconPlacedKey: true,
                                                                   "mixer.jiggler.example": 1])
        suite.expect(exported[lock] == nil && exported[window] == nil, "backup never carries the OTP lock: an export drops both keys")
        let encoded = (try? PropertyListSerialization.data(fromPropertyList: exported, format: .xml, options: 0)) ?? Data()
        let text = String(decoding: encoded, as: UTF8.self)
        suite.expect(!text.contains(seed1Base32) && !text.contains("Secret Issuer") && !text.contains("private-name"),
                     "backup holds no secret, issuer or account name after an account is added")
    }

    // MARK: Lock policy

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private static func policy(_ window: LuskoOTPLockWindow, requireUnlock: Bool = true) -> LuskoOTPLockPolicy {
        LuskoOTPLockPolicy(settings: LuskoOTPLockSettings(requireUnlock: requireUnlock, window: window))
    }

    private static func lockPolicy(_ suite: TestSuite) {
        var locked = policy(.minutes(5))
        suite.expect(locked.state == .locked && !locked.isUnlocked(now: t0), "lock: starts locked")
        locked.authenticated(at: t0)
        suite.expect(locked.isUnlocked(now: t0), "lock: authenticating unlocks")

        for event in LuskoOTPLockEvent.allCases {
            var p = policy(.minutes(15))
            p.authenticated(at: t0)
            _ = p.event(event)
            suite.expect(p.state == .locked && !p.isUnlocked(now: t0.addingTimeInterval(1)), "relocks on \(event)")
        }
        var screen = policy(.minutes(15))
        screen.authenticated(at: t0)
        _ = screen.event(.screenLocked)
        suite.expect(!screen.isUnlocked(now: t0), "relocks on screen lock, whatever the window")

        for minutes in [1, 5, 15] {
            var p = policy(.minutes(minutes))
            p.authenticated(at: t0)
            let n = TimeInterval(minutes * 60)
            suite.expect(p.isUnlocked(now: t0.addingTimeInterval(n - 1)), "relocks at exactly \(minutes) minutes: still open one second before")
            suite.expect(!p.isUnlocked(now: t0.addingTimeInterval(n)), "relocks at exactly \(minutes) minutes: closed at the boundary")
            suite.expect(!p.isUnlocked(now: t0.addingTimeInterval(n + 1)), "relocks at exactly \(minutes) minutes: closed one second after")
            suite.expect(!p.tick(now: t0.addingTimeInterval(n - 1)) && p.tick(now: t0.addingTimeInterval(n)) && p.state == .locked,
                         "relocks at exactly \(minutes) minutes: tick relocks at the boundary only")
        }
        // The window counts from the authentication, not from later activity.
        var counted = policy(.minutes(5))
        counted.authenticated(at: t0)
        _ = counted.tick(now: t0.addingTimeInterval(200))
        _ = counted.panelClosed(now: t0.addingTimeInterval(250))
        suite.expect(counted.isUnlocked(now: t0.addingTimeInterval(299)) && !counted.isUnlocked(now: t0.addingTimeInterval(300)),
                     "lock: the window counts from authentication, not from the last activity")

        var every = policy(.everyOpen)
        every.authenticated(at: t0)
        suite.expect(every.isUnlocked(now: t0.addingTimeInterval(86_400)), "lock: every-open stays open while the panel is")
        suite.expect(every.panelClosed(now: t0.addingTimeInterval(5)) && !every.isUnlocked(now: t0.addingTimeInterval(5)),
                     "lock: every-open relocks when the panel closes")
        var timed = policy(.minutes(5))
        timed.authenticated(at: t0)
        suite.expect(!timed.panelClosed(now: t0.addingTimeInterval(5)) && timed.isUnlocked(now: t0.addingTimeInterval(6)),
                     "lock: a timed window survives the panel closing")

        let off = policy(.minutes(5), requireUnlock: false)
        suite.expect(off.isUnlocked(now: t0), "lock: with the lock off the codes are always readable")
        var turnedOn = off
        turnedOn.apply(LuskoOTPLockSettings(requireUnlock: true, window: .minutes(5)))
        suite.expect(!turnedOn.isUnlocked(now: t0), "lock: turning the lock on locks")
        var shorter = policy(.minutes(15))
        shorter.authenticated(at: t0)
        shorter.apply(LuskoOTPLockSettings(requireUnlock: true, window: .minutes(1)))
        suite.expect(!shorter.isUnlocked(now: t0.addingTimeInterval(60)), "lock: a shorter window applies to the current unlock")
        var backwards = policy(.minutes(5))
        backwards.authenticated(at: t0)
        suite.expect(!backwards.isUnlocked(now: t0.addingTimeInterval(-3_600)), "lock: a clock set back past the unlock does not extend it")

        let on = policy(.minutes(5))
        for action in [LuskoOTPGuardedAction.turnOffLock, .lengthenWindow, .deleteAccount] {
            suite.expect(on.needsFreshAuthentication(action, now: t0), "turning the lock off needs authentication: \(action) always asks")
        }
        var open = policy(.minutes(5))
        open.authenticated(at: t0)
        suite.expect(open.needsFreshAuthentication(.turnOffLock, now: t0) && open.needsFreshAuthentication(.deleteAccount, now: t0)
                        && open.needsFreshAuthentication(.lengthenWindow, now: t0), "lock: an open unlock does not skip them")
        suite.expect(open.needsFreshAuthentication(.editAccount, now: t0) && !off.needsFreshAuthentication(.editAccount, now: t0),
                     "lock: edit asks while the lock is on")
        suite.expect(on.needsFreshAuthentication(.reveal, now: t0) && !open.needsFreshAuthentication(.reveal, now: t0),
                     "lock: reveal asks only while locked")
        suite.expect(!on.needsFreshAuthentication(.addAccount, now: t0), "lock: adding needs no unlock")
        suite.expect(LuskoOTPLockPolicy.lengthens(from: .minutes(5), to: .minutes(15)) && LuskoOTPLockPolicy.lengthens(from: .everyOpen, to: .minutes(1))
                        && !LuskoOTPLockPolicy.lengthens(from: .minutes(5), to: .minutes(1)) && !LuskoOTPLockPolicy.lengthens(from: .minutes(5), to: .minutes(5)),
                     "lock: which changes lengthen the window")
    }

    // MARK: Session

    private final class FakeAuthenticator: LuskoOTPAuthenticating {
        var result: LuskoOTPAuthResult = .success
        var calls = 0
        var invalidations = 0
        var reasons: [String] = []
        var whileAuthenticating: (() -> Void)?
        @MainActor func authenticate(reason: String) async -> LuskoOTPAuthResult {
            calls += 1
            reasons.append(reason)
            whileAuthenticating?()
            return result
        }
        func invalidate() { invalidations += 1 }
    }

    /// A counting store: reads of keys and listings are counted, a read can be made to fail, and creation dates are
    /// strictly increasing so the order is the same on every run.
    private final class CountingStore: LuskoOTPSecretStoring {
        private(set) var secretReads = 0
        private(set) var listCalls = 0
        var failReads = false
        private var accounts: [LuskoOTPAccount] = []
        private var secrets: [String: LuskoOTPSecret] = [:]
        private var serial = 0

        func list() throws -> [LuskoOTPAccount] { listCalls += 1; return accounts }
        func secret(for id: String) throws -> LuskoOTPSecret? {
            secretReads += 1
            if failReads { throw LuskoOTPStoreError.denied }
            return secrets[id]
        }
        func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount {
            serial += 1
            let account = LuskoOTPAccount(id: "id-\(serial)", issuer: draft.issuer, accountName: draft.accountName,
                                          parameters: draft.parameters, createdAt: Date(timeIntervalSince1970: 1_000 + TimeInterval(serial)))
            accounts.append(account)
            secrets[account.id] = draft.secret
            return account
        }
        func update(_ account: LuskoOTPAccount) throws {
            guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { throw LuskoOTPStoreError.notFound }
            accounts[index] = account
        }
        func delete(id: String) throws {
            accounts.removeAll { $0.id == id }
            secrets[id] = nil
        }
        func removeSecretOnly(id: String) { secrets[id] = nil }
    }

    private final class Clock {
        var date = LuskoOTPTests.t0
    }

    @MainActor private final class Rig {
        let store = CountingStore()
        let auth = FakeAuthenticator()
        let clock = Clock()
        let directory = LuskoOTPTests.tempDirectory()
        var settings = LuskoOTPLockSettings(requireUnlock: true, window: .minutes(5))
        var relocks = 0
        var holds: [Bool] = []
        let threads = ThreadLog()
        var session: LuskoOTPSession!

        init() {
            session = LuskoOTPSession(store: store, authenticator: auth,
                                      orderFile: LuskoOTPOrderFile(url: directory.appendingPathComponent("order.json")),
                                      settings: { [unowned self] in self.settings },
                                      now: { [unowned self] in self.threads.note("now"); return self.clock.date },
                                      relocked: { [unowned self] in self.threads.note("relocked"); self.relocks += 1 })
            session.authenticationHold = { [unowned self] begin in self.threads.note("hold"); self.holds.append(begin) }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func unlocked() {
            session.panelOpened()
            _ = LuskoOTPTests.blocking { [session] in await session!.unlock() }
        }
    }

    @MainActor private static func session(_ suite: TestSuite) {
        let rig = Rig()
        let first = try? rig.store.add(draft("Example", "alice"))
        _ = try? rig.store.add(draft("Acme", "bob", seed: seed256))
        let s = rig.session!

        // A locked panel reads no secret, lists no account, and shows nothing.
        s.panelOpened()
        suite.expect(s.panelState == .locked && s.rows().isEmpty && s.codeToCopy(id: first?.id ?? "") == nil,
                     "locked panel reads no secret: it shows no row and copies nothing")
        s.tick()
        suite.expect(rig.store.secretReads == 0 && rig.store.listCalls == 0, "locked panel reads no secret: no key read and no account listed (\(rig.store.secretReads), \(rig.store.listCalls))")

        // Cancel and failure leave it locked.
        rig.auth.result = .cancelled
        _ = blocking { await s.unlock() }
        suite.expect(s.panelState == .locked && rig.store.secretReads == 0, "unlock: cancel leaves the panel locked, no key read")
        rig.auth.result = .failed
        _ = blocking { await s.unlock() }
        suite.expect(s.panelState == .locked && rig.store.secretReads == 0, "unlock: failure leaves the panel locked, no key read")
        rig.auth.result = .unavailable(reason: "no passcode")
        let unavailable = blocking { await s.unlock() }
        suite.expect(unavailable == .unavailable(reason: "no passcode") && s.panelState == .locked, "unlock: unavailable keeps the codes hidden and says why")

        // Success: keys are read, rows carry codes.
        rig.auth.result = .success
        let result = blocking { await s.unlock() }
        suite.expect(result == .success && s.panelState == .list && rig.store.secretReads == 2, "unlock: success reads each key once (\(rig.store.secretReads))")
        suite.expect(rig.auth.reasons.first == LuskoOTPStrings.reasonShowCodes && rig.holds == [true, false, true, false, true, false, true, false],
                     "unlock: the panel is held around every authentication, got \(rig.holds)")
        let at59 = Date(timeIntervalSince1970: 59)
        rig.clock.date = at59
        // Re-authenticate at the new time: the earlier unlock was at t0, a different moment.
        s.handle(.sleep)
        s.panelOpened()
        _ = blocking { await s.unlock() }
        let rows = s.rows()
        suite.expect(rows.count == 2 && rows[0].account.issuer == "Example" && rows[0].code == LuskoOTPCode.totp(secret: secret(), parameters: .default, at: at59)
                        && rows[0].code == "287082" && rows[0].remaining == 1,
                     "rows: the first account's code at t=59 is the RFC 4226 counter 1 value, one second left")
        suite.expect(s.codeToCopy(id: first?.id ?? "") == "287082", "rows: the copied text is the code, without a space")
        let readsAfterUnlock = rig.store.secretReads
        s.tick()
        _ = s.rows()
        suite.expect(rig.store.secretReads == readsAfterUnlock, "rows: ticking does not read keys again")

        // Closing the panel drops the keys.
        s.panelClosed()
        suite.expect(s.rows().isEmpty && s.codeToCopy(id: first?.id ?? "") == nil, "panel: closed means no rows and no copy")
        let before = rig.store.secretReads
        s.panelOpened()
        suite.expect(s.panelState == .list && rig.store.secretReads == before + 2, "panel: reopening inside the window reads the keys again, no prompt")

        // A relock event drops the keys, invalidates the context and tells the copier.
        let relocksBefore = rig.relocks
        let invalidationsBefore = rig.auth.invalidations
        s.handle(.screenLocked)
        suite.expect(s.panelState == .locked && s.rows().isEmpty, "relocks on screen lock: the panel shows nothing")
        suite.expect(rig.auth.invalidations == invalidationsBefore + 1 && rig.relocks == relocksBefore + 1,
                     "relock: the in-memory keys are dropped, the context is invalidated and the pasteboard copy is taken back")
        let readsLocked = rig.store.secretReads
        s.tick()
        s.panelOpened()
        suite.expect(rig.store.secretReads == readsLocked, "relocks on screen lock: no key is read again until the next unlock")

        // The window runs out on a tick.
        _ = blocking { await s.unlock() }
        rig.clock.date = at59.addingTimeInterval(299)
        s.tick()
        suite.expect(s.panelState == .list, "window: still open one second before five minutes")
        rig.clock.date = at59.addingTimeInterval(300)
        s.tick()
        suite.expect(s.panelState == .locked && s.rows().isEmpty, "relocks at exactly 5 minutes: the tick locks the panel")

        // An authentication that finishes after a relock does not unlock.
        let raced = Rig()
        _ = try? raced.store.add(draft())
        raced.session.panelOpened()
        raced.auth.whileAuthenticating = { [raced] in raced.session.handle(.sleep) }
        let staleResult = blocking { [raced] in await raced.session.unlock() }
        suite.expect(staleResult == .cancelled && raced.session.panelState == .locked && raced.store.secretReads == 0,
                     "an unlock that finishes after a relock does not unlock")
        // ... nor one that finishes after the panel closed (an every-open unlock must not outlive the panel).
        let closed = Rig()
        closed.settings = LuskoOTPLockSettings(requireUnlock: true, window: .everyOpen)
        _ = try? closed.store.add(draft())
        closed.session.panelOpened()
        closed.auth.whileAuthenticating = { [closed] in closed.session.panelClosed() }
        _ = blocking { [closed] in await closed.session.unlock() }
        closed.session.panelOpened()
        suite.expect(closed.session.panelState == .locked, "an unlock that finishes after the panel closed does not unlock")

        // The lock off: readable at once, no prompt.
        let open = Rig()
        open.settings = LuskoOTPLockSettings(requireUnlock: false, window: .minutes(5))
        _ = try? open.store.add(draft())
        open.session.panelOpened()
        suite.expect(open.session.panelState == .list && open.auth.calls == 0 && open.session.rows().count == 1, "lock off: the codes show with no prompt")
        // Turning the lock on from outside locks the panel at the next look.
        open.settings = LuskoOTPLockSettings(requireUnlock: true, window: .minutes(5))
        open.session.tick()
        suite.expect(open.session.panelState == .locked && open.session.rows().isEmpty, "lock turned on: the panel locks")

        // A missing key shows as a row that cannot be copied.
        let gap = Rig()
        gap.settings = LuskoOTPLockSettings(requireUnlock: false, window: .minutes(5))
        let present = try? gap.store.add(draft("Here", "a"))
        let missing = try? gap.store.add(draft("Gone", "b"))
        if let missing { gap.store.removeSecretOnly(id: missing.id) }
        gap.session.panelOpened()
        let gapRows = gap.session.rows()
        suite.expect(gapRows.count == 2 && gapRows.first(where: { $0.id == missing?.id })?.code == nil && gap.session.codeToCopy(id: missing?.id ?? "") == nil
                        && gapRows.first(where: { $0.id == present?.id })?.code != nil, "rows: a missing key is a row with no code and nothing to copy")

        // A Keychain failure is a banner, not a crash and not a deletion.
        let denied = Rig()
        denied.settings = LuskoOTPLockSettings(requireUnlock: false, window: .minutes(5))
        _ = try? denied.store.add(draft())
        denied.store.failReads = true
        denied.session.panelOpened()
        suite.expect(denied.session.panelState == .keychainDenied && denied.session.rows().isEmpty, "keychain denied: a banner and no rows")
        denied.store.failReads = false
        denied.session.retry()
        suite.expect(denied.session.panelState == .list && denied.session.rows().count == 1 && ((try? denied.store.list())?.count == 1), "keychain denied: Retry works and nothing was deleted")

        // Adding: no prompt, and order.json holds ids only.
        let adding = Rig()
        let added = try? adding.session.add(draft("Added", "z"))
        suite.expect(added != nil && adding.auth.calls == 0, "add: needs no unlock")
        let orderText = (try? String(contentsOf: adding.directory.appendingPathComponent("order.json"), encoding: .utf8)) ?? ""
        suite.expect(orderText == "[\"\(added?.id ?? "")\"]" && !orderText.contains(seed1Base32) && !orderText.contains("Added"),
                     "metadata holds no secret: order.json is the id list and nothing else, got \(orderText)")
    }

    /// The race this guards: `unlock()` used to resume on a pool thread after the system prompt, so the write of the
    /// unlock (policy, keys, hold, clock read) ran beside the panel's once-a-second `tick()` and `rows()` on the main
    /// thread. Every touch of the session's state after the `await` must be on the main thread.
    @MainActor private static func sessionRunsOnMainThread(_ suite: TestSuite) {
        let rig = Rig()
        _ = try? rig.store.add(draft())
        let s = rig.session!
        s.panelOpened()
        let first = blocking { await s.unlock() }
        suite.expect(first == .success && s.panelState == .list, "main thread: an unlock after the prompt unlocks")
        // A relock while the prompt is up, then the late result: the guard drops it, still on the main thread.
        s.handle(.sleep)
        rig.auth.whileAuthenticating = { [rig] in rig.session.handle(.sleep) }
        let late = blocking { await s.unlock() }
        suite.expect(late == .cancelled && s.panelState == .locked, "main thread: a late unlock after a relock is still dropped")
        suite.expect(rig.threads.names.contains("hold") && rig.threads.names.contains("now") && rig.threads.offMain.isEmpty,
                     "main thread: the end of an unlock touches the session only on the main thread (off main: \(rig.threads.offMain))")
    }

    @MainActor private static func guardedActions(_ suite: TestSuite) {
        let rig = Rig()
        let account = try? rig.store.add(draft("Example", "alice"))
        let id = account?.id ?? ""
        let s = rig.session!

        // Delete asks every time, even with an open unlock, and a refusal deletes nothing.
        rig.unlocked()
        suite.expect(s.panelState == .list, "guarded: the panel is unlocked before the actions")
        rig.auth.result = .cancelled
        let calls = rig.auth.calls
        let refused = blocking { (try? await s.delete(id: id)) } ?? true
        suite.expect(refused == false && ((try? rig.store.list())?.count == 1) && rig.auth.calls == calls + 1,
                     "deleting needs authentication: a cancelled prompt deletes nothing")
        rig.auth.result = .success
        let allowed = blocking { (try? await s.delete(id: id)) } ?? false
        suite.expect(allowed == true && ((try? rig.store.list())?.isEmpty ?? false), "deleting needs authentication: after success the account and its key go")

        // Edit asks while the lock is on.
        let editable = try? rig.store.add(draft("Before", "e"))
        rig.auth.result = .failed
        if var edit = editable {
            edit.issuer = "After"
            let edited = blocking { [edit] in (try? await s.update(edit)) } ?? true
            suite.expect(edited == false && (try? rig.store.list())?.first?.issuer == "Before", "editing needs authentication while the lock is on")
            rig.auth.result = .success
            let done = blocking { [edit] in (try? await s.update(edit)) } ?? false
            suite.expect(done == true && (try? rig.store.list())?.first?.issuer == "After", "editing: after success the change is saved")
        }

        // Turning the lock off, and lengthening the window, ask first and write nothing when refused.
        let name = "vorss.tests.lusko-otp"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        rig.auth.result = .cancelled
        let off = LuskoOTPLockSettings(requireUnlock: false, window: .minutes(5))
        let offDone = blocking { [held = Unsafe(value: defaults)] in await s.changeLock(to: off, defaults: held.value) }
        suite.expect(offDone == false && defaults.object(forKey: LuskoOTPDefaults.requireUnlockKey) == nil,
                     "turning the lock off needs authentication: a cancelled prompt writes nothing")
        let longer = LuskoOTPLockSettings(requireUnlock: true, window: .minutes(15))
        let longerDone = blocking { [held = Unsafe(value: defaults)] in await s.changeLock(to: longer, defaults: held.value) }
        suite.expect(longerDone == false && defaults.object(forKey: LuskoOTPDefaults.lockWindowKey) == nil,
                     "lengthening the window needs authentication: a cancelled prompt writes nothing")
        // Tightening goes straight through.
        let shorter = LuskoOTPLockSettings(requireUnlock: true, window: .minutes(1))
        let callsBefore = rig.auth.calls
        let shorterDone = blocking { [held = Unsafe(value: defaults)] in await s.changeLock(to: shorter, defaults: held.value) }
        suite.expect(shorterDone == true && rig.auth.calls == callsBefore && defaults.integer(forKey: LuskoOTPDefaults.lockWindowKey) == 1,
                     "a shorter window needs no prompt")
        rig.auth.result = .success
        let offOK = blocking { [held = Unsafe(value: defaults)] in await s.changeLock(to: off, defaults: held.value) }
        suite.expect(offOK == true && LuskoOTPLockSettings.read(defaults).requireUnlock == false, "turning the lock off: after success it is written")
        // With nothing to authenticate with, the lock may be switched off, and only that.
        let bare = Rig()
        bare.auth.result = .unavailable(reason: "none")
        let bareOff = blocking { [bare, held = Unsafe(value: defaults)] in await bare.session.changeLock(to: off, defaults: held.value) }
        suite.expect(bareOff == true, "turning the lock off: allowed when the Mac has nothing to authenticate with")
        bare.settings = LuskoOTPLockSettings(requireUnlock: true, window: .minutes(5))
        let bareDelete = blocking { [bare] in (try? await bare.session.delete(id: "x")) } ?? true
        suite.expect(bareDelete == false, "deleting still needs authentication when the Mac has nothing to authenticate with")
    }

    // MARK: Pasteboard

    private static func pasteboardPlan(_ suite: TestSuite) {
        let plan = LuskoOTPPasteboardPlan.forCode("123 456")
        suite.expect(plan.code == "123456", "copy: the copied code has no space")
        suite.expect(plan.types == ["public.utf8-plain-text", "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"],
                     "copied code carries concealed and transient marks, got \(plan.types)")
        suite.expect(plan.currentHostOnly, "copy: the item stays on this Mac")
        let ours = 41
        suite.expect(!LuskoOTPClearPolicy.shouldClear(ourChangeCount: ours, currentChangeCount: ours + 1, elapsed: 600),
                     "never clears a copy that is not ours")
        suite.expect(!LuskoOTPClearPolicy.shouldClear(ourChangeCount: ours, currentChangeCount: ours, elapsed: 29.9),
                     "clear: ours and under 30 s waits")
        suite.expect(LuskoOTPClearPolicy.shouldClear(ourChangeCount: ours, currentChangeCount: ours, elapsed: 30)
                        && LuskoOTPClearPolicy.shouldClear(ourChangeCount: ours, currentChangeCount: ours, elapsed: 31),
                     "clear: ours at 30 s or later clears")
    }

    private final class FakeBoard: LuskoOTPBoard {
        var count = 100
        var holds: String?
        var plans: [LuskoOTPPasteboardPlan] = []
        var clears = 0
        func write(_ plan: LuskoOTPPasteboardPlan) -> Int { count += 1; holds = plan.code; plans.append(plan); return count }
        func currentChangeCount() -> Int { count }
        func clear() { count += 1; holds = nil; clears += 1 }
        func someoneElseCopies(_ text: String) { count += 1; holds = text }
    }

    private static func pasteboardEngine(_ suite: TestSuite) {
        let board = FakeBoard()
        let engine = LuskoOTPCopyEngine(board: board)
        engine.copy(code: "123 456", now: t0)
        suite.expect(board.holds == "123456" && engine.hasPendingCopy, "engine: the code is on the board")
        engine.expire(now: t0.addingTimeInterval(29))
        suite.expect(board.holds == "123456" && board.clears == 0, "engine: not cleared before 30 s")
        engine.expire(now: t0.addingTimeInterval(30))
        suite.expect(board.holds == nil && board.clears == 1 && !engine.hasPendingCopy, "engine: cleared at 30 s")

        board.holds = nil
        engine.copy(code: "654321", now: t0)
        board.someoneElseCopies("their text")
        engine.expire(now: t0.addingTimeInterval(120))
        suite.expect(board.holds == "their text" && board.clears == 1 && !engine.hasPendingCopy,
                     "never clears a copy that is not ours: someone else's copy stays after 120 s")

        engine.copy(code: "111111", now: t0)
        engine.clearIfOurs()
        suite.expect(board.holds == nil && board.clears == 2 && !engine.hasPendingCopy, "engine: a relock takes our copy back at once")
        engine.copy(code: "222222", now: t0)
        board.someoneElseCopies("theirs")
        engine.clearIfOurs()
        suite.expect(board.holds == "theirs" && board.clears == 2, "never clears a copy that is not ours: a relock leaves another app's copy")
        engine.clearIfOurs()
        suite.expect(board.clears == 2, "engine: with nothing of ours pending a relock clears nothing")

        // A second copy supersedes the first: only the latest is ours, and its own 30 s apply.
        engine.copy(code: "333333", now: t0)
        engine.copy(code: "444444", now: t0.addingTimeInterval(25))
        engine.expire(now: t0.addingTimeInterval(31))
        suite.expect(board.holds == "444444", "engine: the first copy's timer does not clear the second copy early")
    }

    /// The shipped write on a private pasteboard: the types a clipboard history reads to decide to skip it.
    private static func pasteboardWrite(_ suite: TestSuite) {
        let board = NSPasteboard(name: NSPasteboard.Name("vorss.tests.lusko-otp.\(UUID().uuidString)"))
        board.clearContents()
        board.setString("old", forType: .string)
        let count = board.writeOTPPlan(LuskoOTPPasteboardPlan.forCode("123 456"))
        let types = (board.types ?? []).map(\.rawValue)
        suite.expect(board.string(forType: .string) == "123456" && count == board.changeCount, "write: the code is the text and the count is ours")
        suite.expect(types.contains("org.nspasteboard.ConcealedType") && types.contains("org.nspasteboard.TransientType"),
                     "copied code carries concealed and transient marks: on the real pasteboard, got \(types)")
        suite.expect(ClipboardHistorySensitiveText.isConcealed(types) && ClipboardHistorySensitiveText.isTransient(types),
                     "write: clipboard history treats the item as secret")
        suite.expect(board.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) != "old", "write: the old item is gone")
        board.releaseGlobally()
    }

    // MARK: Clipboard history

    private final class OneBoard: LuskoClipDragBoard {
        var types: [String]
        var list: [LuskoClipDragItem]
        init(types: [String], list: [LuskoClipDragItem]) { self.types = types; self.list = list }
        var isGeneralPasteboard: Bool { false }
        func typeIdentifiers() -> [String] { types }
        func items() -> [LuskoClipDragItem] { list }
    }

    private final class RichBoard: LuskoClipRichBoard {
        var changeCount = 7
        var typeNames = ["public.utf8-plain-text", "public.rtf"]
        var plainString: String?
        func flavour(_ type: String) -> Data? { type == "public.rtf" ? Data("{\\rtf1 x}".utf8) : nil }
        init(_ text: String) { plainString = text }
    }

    private static func historyRule(_ suite: TestSuite) {
        let link = "otpauth://totp/Example:alice?secret=\(seed1Base32)&issuer=Example"
        let migration = "otpauth-migration://offline?data=CkAKFDEyMzQ1Njc4OTAxMjM0NTY3ODkw"
        for text in [link, migration, "  OTPAUTH://totp/x?secret=A\n", "\tOtpAuth-Migration://offline?data=A"] {
            suite.expect(ClipboardHistorySensitiveText.isOTPProvisioning(text), "isOTPProvisioning: \(text.prefix(24))")
        }
        for text in ["https://example.com/otpauth://x", "my otpauth: note", "otpauthentic", "", "123456", "otp://totp"] {
            suite.expect(!ClipboardHistorySensitiveText.isOTPProvisioning(text), "isOTPProvisioning is false for \"\(text)\"")
        }
        // The capture gate, with the sensitive filter OFF and ON.
        suite.expect(!ClipboardHistoryCapturePolicy.keepsText(link, filterSensitive: false), "history skips otpauth with the filter off")
        suite.expect(!ClipboardHistoryCapturePolicy.keepsText(link, filterSensitive: true), "history skips otpauth with the filter on")
        suite.expect(!ClipboardHistoryCapturePolicy.keepsText(migration, filterSensitive: false), "history skips otpauth-migration with the filter off")
        suite.expect(ClipboardHistoryCapturePolicy.keepsText("hello world", filterSensitive: false)
                        && ClipboardHistoryCapturePolicy.keepsText("hello world", filterSensitive: true),
                     "history: ordinary text is still kept")
        suite.expect(!ClipboardHistoryCapturePolicy.keepsText("api_key=abcdef123456", filterSensitive: true)
                        && ClipboardHistoryCapturePolicy.keepsText("api_key=abcdef123456", filterSensitive: false),
                     "history: the sensitive filter still follows the preference for other text")

        // The Organizer's drop path: refused whole, like a concealed drop.
        let drop = OneBoard(types: ["public.utf8-plain-text"], list: [LuskoClipDragItem(text: link)])
        suite.expect(LuskoClipAdd.inputs(from: drop) == .failure(.concealed), "Organizer drop of an otpauth link is refused as concealed")
        let webDrop = OneBoard(types: ["public.url"], list: [LuskoClipDragItem(webURL: URL(string: "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ"))])
        suite.expect(LuskoClipAdd.inputs(from: webDrop) == .failure(.concealed), "Organizer drop of an otpauth address is refused as concealed")
        let mixed = OneBoard(types: ["public.utf8-plain-text"], list: [LuskoClipDragItem(text: "fine"), LuskoClipDragItem(text: link)])
        suite.expect(LuskoClipAdd.inputs(from: mixed) == .failure(.concealed), "Organizer drop with one otpauth link among others is refused whole")
        let fine = OneBoard(types: ["public.utf8-plain-text"], list: [LuskoClipDragItem(text: "fine")])
        suite.expect(LuskoClipAdd.inputs(from: fine) == .success([.text("fine")]), "Organizer drop of ordinary text still adds")

        // The drag reader, on a private pasteboard: the items are dropped and never held.
        let board = NSPasteboard(name: NSPasteboard.Name("vorss.tests.lusko-otp.drag.\(UUID().uuidString)"))
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(link, forType: .string)
        board.writeObjects([item])
        if let snapshot = LuskoClipDragRead.snapshot(from: board) {
            suite.expect(snapshot.dragItems.isEmpty && ClipboardHistorySensitiveText.isConcealed(snapshot.types),
                         "drag read: an otpauth link is not read into items and the snapshot is marked concealed")
            suite.expect(LuskoClipAdd.inputs(from: snapshot) == .failure(.concealed), "drag read: the add path refuses it")
        } else {
            suite.expect(false, "drag read: the private board could not be read")
        }
        board.releaseGlobally()
        let plainBoard = NSPasteboard(name: NSPasteboard.Name("vorss.tests.lusko-otp.drag.\(UUID().uuidString)"))
        plainBoard.clearContents()
        let plainItem = NSPasteboardItem()
        plainItem.setString("fine text", forType: .string)
        plainBoard.writeObjects([plainItem])
        suite.expect(LuskoClipDragRead.snapshot(from: plainBoard)?.dragItems.first?.text == "fine text", "drag read: ordinary text is still read")
        plainBoard.releaseGlobally()

        // The rich-text read: refused for a setup link, kept for ordinary text.
        suite.expect(LuskoClipRich.read(board: RichBoard(link), accepted: 7, text: link) == nil, "rich read: an otpauth link is never read")
        suite.expect(LuskoClipRich.read(board: RichBoard("fine"), accepted: 7, text: "fine") != nil, "rich read: ordinary text still keeps its formatting")
    }

    // MARK: Fail-open regressions (security review)

    @MainActor private static func failOpenRegressions(_ suite: TestSuite) {
        // Re-windowing an active unlock never extends or removes its deadline.
        var toEvery = policy(.minutes(5))
        toEvery.authenticated(at: t0)
        toEvery.apply(LuskoOTPLockSettings(requireUnlock: true, window: .everyOpen))
        suite.expect(!toEvery.isUnlocked(now: t0.addingTimeInterval(1)) && toEvery.state == .locked,
                     "changing the window to every-open never removes the deadline: it relocks")
        var longer = policy(.minutes(5))
        longer.authenticated(at: t0)
        longer.apply(LuskoOTPLockSettings(requireUnlock: true, window: .minutes(15)))
        suite.expect(longer.isUnlocked(now: t0.addingTimeInterval(299)) && !longer.isUnlocked(now: t0.addingTimeInterval(300)),
                     "changing the window to a longer one never extends the current unlock")
        suite.expect(longer.tick(now: t0.addingTimeInterval(300)) && longer.state == .locked,
                     "tick enforces the original deadline after a longer window was chosen")
        var shorter = policy(.minutes(15))
        shorter.authenticated(at: t0)
        shorter.apply(LuskoOTPLockSettings(requireUnlock: true, window: .minutes(1)))
        suite.expect(!shorter.isUnlocked(now: t0.addingTimeInterval(60)) && shorter.tick(now: t0.addingTimeInterval(60)),
                     "changing the window to a shorter one clamps the deadline")
        var everyThenTimed = policy(.everyOpen)
        everyThenTimed.authenticated(at: t0)
        everyThenTimed.apply(LuskoOTPLockSettings(requireUnlock: true, window: .minutes(1)))
        suite.expect(everyThenTimed.isUnlocked(now: t0.addingTimeInterval(59)) && !everyThenTimed.isUnlocked(now: t0.addingTimeInterval(60)),
                     "moving from every-open to a timed window gives it a deadline")

        // Only "no passcode" lets the lock come off without a prompt.
        let domain = LuskoOTPAuthMapping.localAuthenticationDomain
        suite.expect(LuskoOTPAuthMapping.probeFailure(domain: domain, code: -5) == .unavailable(reason: LuskoOTPStrings.noPasscode),
                     "only passcodeNotSet is unavailable")
        for (label, code) in [("biometry lockout", -8), ("not interactive", -1004), ("system cancel", -4), ("biometry not available", -6), ("unknown", -9999)] {
            suite.expect(LuskoOTPAuthMapping.probeFailure(domain: domain, code: code) == .failed, "a probe error other than passcodeNotSet counts as failed: \(label)")
        }
        suite.expect(LuskoOTPAuthMapping.probeFailure(domain: "NSOSStatusErrorDomain", code: -5) == .failed
                        && LuskoOTPAuthMapping.probeFailure(domain: nil, code: nil) == .failed,
                     "a probe error from another domain, or none, counts as failed")
        let rig = Rig()
        rig.auth.result = .failed
        let off = LuskoOTPLockSettings(requireUnlock: false, window: .minutes(5))
        let name = "vorss.tests.lusko-otp"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let allowed = blocking { [rig, held = Unsafe(value: defaults)] in await rig.session.changeLock(to: off, defaults: held.value) }
        suite.expect(allowed == false && defaults.object(forKey: LuskoOTPDefaults.requireUnlockKey) == nil,
                     "a failed authentication never lets the lock be turned off")
    }
}
