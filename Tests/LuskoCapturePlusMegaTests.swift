// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b: the MEGA destination (docs/lusko/WPG-SHOTTR.md §9.1:
// MC1 to MC16). Everything runs against `LuskoFakeMegaClient`, an in-memory
// store and a scratch directory; the SDK is never linked into the test binary.
// The canary password and code below are fixed strings so a test can search
// for them. Every expectation is a hardcoded value.

import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoCapturePlusMegaTests {
    static let canaryPassword = "pw-CANARY-7f3"
    static let canaryCode = "913577"

    static func run(_ suite: TestSuite) {
        // Redaction (MC3)
        suite.run("RedactionTests.testRemovesLinkFragmentSidEmailAndCanary") { testRedaction(suite) }
        suite.run("RedactionTests.testSecretsAreScopedToTheirRegistration") { testRedactionScope(suite) }
        suite.run("RedactionTests.testLogFunnelRedactsBeforeAnythingIsWritten") { testLogFunnel(suite) }
        // Support (MC6, MC12, MC13, MC15)
        suite.run("MegaErrorMapperTests.testEveryRowOfTheTableMapsToItsNamedReason") { testErrorMapper(suite) }
        suite.run("OneShotTests.testSecondResumeIsDroppedAndCounted") { testOneShot(suite) }
        suite.run("MegaLinkTests.testAcceptsOnlyHttpsMegaNzFileLinksWithKey") { testLinkValidation(suite) }
        suite.run("MegaUploadPlanTests.testNoUploadBeforeNodesCurrentAndResumedLuskoTransfersCancelled") { testGate(suite) }
        suite.run("MegaUploadPlanTests.testCancelWhileWaitingForTheGateEndsTheWait") { testGateCancel(suite) }
        // Keychain (MC4)
        suite.run("MegaKeychainSpecTests.testGenericPasswordNotSynchronizableServicePerVariant") { testKeychainSpec(suite) }
        suite.run("MegaKeychainSpecTests.testRealLoginKeychainRoundTrip") { testKeychainRoundTrip(suite) }
        // Login flow (MC1, MC5, MC10, MC14)
        suite.run("MegaLoginFlowTests.testOnlySessionReachesStore") { testOnlySessionReachesStore(suite) }
        suite.run("MegaLoginFlowTests.testMFARequiredShowsCodeAndWrongCodeIsWrongCode") { testMFA(suite) }
        suite.run("MegaLoginFlowTests.testWrongPasswordStoresNothing") { testWrongPassword(suite) }
        suite.run("MegaLoginFlowTests.testESIDOnResumeDeletesSessionAndRequiresSignIn") { testESID(suite) }
        suite.run("MegaLoginFlowTests.testSignOutDeletesKeychainItemAndBasePath") { testSignOut(suite) }
        // Config and destinations (MC2, MC9)
        suite.run("CapturePlusConfigTests.testEncodedConfigContainsNoCanaryAndNoSecretKeys") { testConfigNoSecrets(suite) }
        suite.run("CapturePlusConfigTests.testMegaDestinationRoundTripsAndKeepsExtras") { testMegaRoundTrip(suite) }
        suite.run("CapturePlusConfigTests.testValidateRejectsMegaWithoutAccountOrRelativeFolder") { testMegaValidate(suite) }
        suite.run("DestinationTests.testSendRejectsUnknownDestinationId") { testUnknownDestination(suite) }
        // Send flow (MC7, MC8, MC11)
        suite.run("MegaUploadPlanTests.testRefusesUploadWhenSessionAccountDiffers") { testAccountBinding(suite) }
        suite.run("MegaUploadPlanTests.testExportOnlyWhenEnabledAndConfirmed") { testExportGate(suite) }
        suite.run("MegaUploadPlanTests.testCancelFiresTokenThrowsCancelledAndNeverExports") { testCancel(suite) }
        suite.run("MegaUploadPlanTests.testDefaultFolderCreatedOnFirstUseAndHandleRemembered") { testDefaultFolder(suite) }
        suite.run("MegaUploadPlanTests.testGoneFolderIsReportedNotReplaced") { testGoneFolder(suite) }
        suite.run("MegaUploadPlanTests.testNeverReusesARemoteFileName") { testRemoteNames(suite) }
        suite.run("MegaUploadPlanTests.testTempCopyIsPrivateAndRemovedOnEveryExit") { testTempCopy(suite) }
        suite.run("MegaUploadPlanTests.testFailuresAreNamedAndSignedOutResumesFromTheSession") { testFailuresAndResume(suite) }
        suite.run("MegaUploadPlanTests.testSinkReportsOutcomeAndUpdatedDestination") { testSink(suite) }
        suite.run("MegaUploadPlanTests.testColdSignInShowsFinishingOnMegaAndCancelStaysAvailable") { testColdSettling(suite) }
        suite.run("MegaUploadPlanTests.testSlowFolderCreationIsReportedAsSettlingAndFastStepsAreNot") { testSlowFolder(suite) }
        suite.run("MegaUploadPlanTests.testInvalidLinkFromMegaIsRefused") { testInvalidLinkRefused(suite) }
        // Thumbnails
        suite.run("MegaThumbnailTests.testThumbnailIs120SquareAndPreviewKeepsAspect") { testThumbnails(suite) }
        // Factory (MC16)
        suite.run("MegaFactoryTests.testUnavailableClientWhenSdkNotLinked") { testFactory(suite) }
    }

    // MARK: helpers

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let result = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task {
            result.value = await body()
            done.signal()
        }
        done.wait()
        return result.value!
    }

    /// Like `blocking`, but gives up after `seconds` and returns nil, so a call
    /// that waits forever is a named failure instead of a hung run.
    private static func blocking<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async -> T) -> T? {
        let result = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task {
            result.value = await body()
            done.signal()
        }
        return done.wait(timeout: .now() + seconds) == .success ? result.value : nil
    }

    private static func scratch(_ suite: TestSuite, _ name: String) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lusko-mega-test-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.resolvingSymlinksInPath()
        } catch {
            suite.expect(false, "\(name): a scratch directory could be created: \(error)")
            return nil
        }
    }

    /// A real PNG (so ImageIO decodes it), `width` x `height`, solid colour.
    private static func pngData(width: Int, height: Int) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    private static func dimensions(of data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private static func megaDestination(account: String = "tester@example.com", handle: UInt64? = nil,
                                        path: String = "/Lusko/Screenshots", export: Bool = true,
                                        confirmed: Bool = false) -> LuskoMegaDestination {
        LuskoMegaDestination(id: "mega-1", label: "MEGA", account: account, folderHandle: handle,
                             folderPath: path, exportLink: export, linkConfirmed: confirmed)
    }

    private struct Rig {
        let client: LuskoFakeMegaClient
        let store: LuskoInMemorySessionStore
        let cache: URL
        let temp: URL
        let login: LuskoMegaLoginFlow
        let flow: LuskoMegaSendFlow
    }

    private static func makeRig(_ suite: TestSuite, _ name: String, signedIn: Bool = true, settleAfter: TimeInterval = 3,
                            configure: (LuskoFakeMegaClient) -> Void = { _ in }) -> Rig? {
        guard let root = scratch(suite, name) else { return nil }
        let client = LuskoFakeMegaClient()
        configure(client)
        let store = LuskoInMemorySessionStore()
        let cache = root.appendingPathComponent("MEGA", isDirectory: true)
        let temp = root.appendingPathComponent("tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let login = LuskoMegaLoginFlow(client: client, store: store, cachePath: cache)
        if signedIn {
            let step = blocking { await login.signIn(email: client.email, password: client.password, code: client.pin) }
            suite.expect(step == .signedIn(email: client.email), "\(name): the rig signs in: got \(step)")
        }
        return Rig(client: client, store: store, cache: cache, temp: temp, login: login,
                   flow: LuskoMegaSendFlow(client: client, login: login, tempRoot: temp, settleNoticeAfter: settleAfter))
    }

    private static func send(_ rig: Rig, _ destination: LuskoMegaDestination, png: Data? = nil,
                             name: String = "Shot.png",
                             confirm: @escaping @Sendable () async -> Bool = { true },
                             progress: @escaping @Sendable (LuskoMegaProgress) -> Void = { _ in }) -> LuskoMegaSendResult {
        let data = png ?? pngData(width: 40, height: 30)
        return blocking {
            await rig.flow.send(data: data, preferredName: name, destination: destination,
                                confirmLink: confirm, progress: progress)
        }
    }

    // MARK: MC3 redaction

    private static func testRedaction(_ suite: TestSuite) {
        let name = "RedactionTests.testRemovesLinkFragmentSidEmailAndCanary"
        suite.expect(LuskoRedaction.redact("https://mega.nz/file/abc#KEY") == "https://mega.nz/file/abc#…",
                     "\(name): a URL fragment is removed: got \(LuskoRedaction.redact("https://mega.nz/file/abc#KEY"))")
        suite.expect(LuskoRedaction.redact("copied mega.nz/file/abc#KEY2 ok") == "copied mega.nz/file/abc#… ok",
                     "\(name): a bare mega.nz link loses its key: got \(LuskoRedaction.redact("copied mega.nz/file/abc#KEY2 ok"))")
        suite.expect(LuskoRedaction.redact("GET /cs?id=1&sid=XYZ123&x=2") == "GET /cs?id=1&sid=…&x=2",
                     "\(name): sid= is removed: got \(LuskoRedaction.redact("GET /cs?id=1&sid=XYZ123&x=2"))")
        suite.expect(LuskoRedaction.redact(#"{"sid":"SECRETSID","a":1}"#) == #"{"sid":"…","a":1}"#,
                     "\(name): a JSON sid is removed: got \(LuskoRedaction.redact(#"{"sid":"SECRETSID","a":1}"#))")
        suite.expect(LuskoRedaction.redact("login password=hunter2 pin=123456") == "login password=… pin=…",
                     "\(name): named secrets are removed: got \(LuskoRedaction.redact("login password=hunter2 pin=123456"))")
        suite.expect(LuskoRedaction.redact("account max@example.com signed in") == "account s***@example.com signed in",
                     "\(name): an email shows as s***@domain: got \(LuskoRedaction.redact("account max@example.com signed in"))")
        suite.expect(LuskoRedaction.redact("plain text, nothing to hide") == "plain text, nothing to hide",
                     "\(name): ordinary text is untouched")
        LuskoRedaction.register(canaryPassword)
        LuskoRedaction.register(canaryCode)
        let line = LuskoRedaction.redact("attempt \(canaryPassword) / \(canaryCode) end")
        LuskoRedaction.unregister(canaryPassword)
        LuskoRedaction.unregister(canaryCode)
        suite.expect(line == "attempt … / … end", "\(name): registered secrets are replaced: got \(line)")
    }

    private static func testRedactionScope(_ suite: TestSuite) {
        let name = "RedactionTests.testSecretsAreScopedToTheirRegistration"
        let before = LuskoRedaction.registeredSecretCount
        LuskoRedaction.register("scoped-secret-1")
        LuskoRedaction.register("scoped-secret-1")
        LuskoRedaction.unregister("scoped-secret-1")
        suite.expect(LuskoRedaction.redact("x scoped-secret-1 y") == "x … y",
                     "\(name): still replaced while one registration is left")
        LuskoRedaction.unregister("scoped-secret-1")
        suite.expect(LuskoRedaction.redact("x scoped-secret-1 y") == "x scoped-secret-1 y",
                     "\(name): no longer replaced once every registration ended")
        suite.expect(LuskoRedaction.registeredSecretCount == before, "\(name): nothing is left registered")
    }

    private static func testLogFunnel(_ suite: TestSuite) {
        let name = "RedactionTests.testLogFunnelRedactsBeforeAnythingIsWritten"
        let lines = Box<[String]>([])
        LuskoCapturePlusLog.tap = { lines.value.append($0) }
        defer { LuskoCapturePlusLog.tap = nil }
        LuskoCapturePlusLog.line("link https://mega.nz/file/zzz#SECRETKEY for max@example.com sid=ABC")
        suite.expect(lines.value == ["link https://mega.nz/file/zzz#… for s***@example.com sid=…"],
                     "\(name): the funnel redacts: got \(lines.value)")
    }

    // MARK: MC12, MC13, MC6, MC15

    private static func testErrorMapper(_ suite: TestSuite) {
        let name = "MegaErrorMapperTests.testEveryRowOfTheTableMapsToItsNamedReason"
        typealias Row = (Int, LuskoMegaCallContext, LuskoMegaError)
        let rows: [Row] = [
            (-26, .login, .twoFactorRequired),
            (-5, .loginWithPIN, .wrongCode),
            (-5, .login, .wrongPassword),
            (-9, .login, .wrongPassword),
            (-9, .loginWithPIN, .wrongPassword),
            (-11, .login, .wrongPassword),
            (-2, .login, .wrongPassword),
            (-15, .resume, .sessionExpired),
            (-15, .upload, .sessionExpired),
            (-9, .resume, .sessionExpired),
            (-17, .upload, .overQuota),
            (-29, .upload, .overQuota),
            (-16, .upload, .accountBlocked),
            (-16, .login, .accountBlocked),
            (-4, .upload, .rateLimited),
            (-6, .upload, .rateLimited),
            (-19, .upload, .rateLimited),
            (-3, .upload, .transient),
            (-18, .upload, .transient),
            (-9, .upload, .folderGone),
            (-9, .folder, .folderGone),
            (-11, .upload, .folderNotWritable),
            (-21, .upload, .localFileMissing),
            (-5, .upload, .server(code: -5)),
            (-1234, .folder, .server(code: -1234)),
        ]
        for (code, context, expected) in rows {
            let got = LuskoMegaErrorMapper.map(code: code, context: context)
            suite.expect(got == expected, "\(name): code \(code) in \(context) is \(expected): got \(got)")
        }
    }

    private static func testOneShot(_ suite: TestSuite) {
        let name = "OneShotTests.testSecondResumeIsDroppedAndCounted"
        let shotBox = Box<LuskoOneShot<Int>?>(nil)
        let value: Int = blocking {
            try! await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
                let shot = LuskoOneShot(continuation)
                shotBox.value = shot
                shot.resume(.success(7))
            }
        }
        suite.expect(value == 7, "\(name): the first resume delivers: got \(value)")
        let shot = shotBox.value!
        let second = shot.resume(.success(8))
        let third = shot.resume(.failure(LuskoMegaError.network))
        suite.expect(second == false && third == false, "\(name): later resumes report not-resumed")
        suite.expect(shot.duplicateCount == 2, "\(name): both dropped resumes are counted: got \(shot.duplicateCount)")
    }

    private static func testLinkValidation(_ suite: TestSuite) {
        let name = "MegaLinkTests.testAcceptsOnlyHttpsMegaNzFileLinksWithKey"
        let good = ["https://mega.nz/file/AbCd1234#KeyKey_-9", "https://mega.nz/file/x#y"]
        let bad = ["http://mega.nz/file/AbCd1234#Key", "https://evil.example/file/AbCd1234#Key",
                   "https://mega.nz/file/AbCd1234", "https://mega.nz/file/#Key", "https://mega.nz/folder/AbCd1234#Key",
                   "https://mega.nz.evil.example/file/AbCd1234#Key", "https://user@mega.nz/file/AbCd1234#Key",
                   "https://mega.nz/file/AbCd1234?x=1#Key", "https://mega.nz/file/AbCd 1234#Key", "mega.nz/file/a#b",
                   "https://mega.nz/file/AbCd1234#", "", "javascript:alert(1)"]
        for link in good { suite.expect(LuskoMegaLink.isValidFileLink(link), "\(name): accepts \(link)") }
        for link in bad { suite.expect(!LuskoMegaLink.isValidFileLink(link), "\(name): rejects \(link)") }
    }

    private static func testGate(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testNoUploadBeforeNodesCurrentAndResumedLuskoTransfersCancelled"
        let client = LuskoFakeMegaClient()
        client.opensGateOnSignIn = false
        _ = blocking { try? await client.login(email: client.email, password: client.password, pin: client.pin) }
        let started = Box(false)
        let finished = Box(false)
        let request = LuskoMegaUploadRequest(id: UUID(), localFile: URL(fileURLWithPath: "/dev/null"),
                                             fileName: "a.png", parent: 1, thumbnail: nil, preview: nil)
        let done = DispatchSemaphore(value: 0)
        Task {
            started.value = true
            _ = try? await client.upload(request) { _ in }
            finished.value = true
            done.signal()
        }
        Thread.sleep(forTimeInterval: 0.15)
        suite.expect(started.value && client.startedUploads == 0,
                     "\(name): nothing is uploaded while the node tree is not current: started=\(client.startedUploads)")
        suite.expect(!finished.value, "\(name): the send is still waiting")
        let mine = LuskoMegaAppData.make(UUID(uuidString: "11111111-2222-3333-4444-555555555555")!)
        client.simulateNodesCurrent(resumed: [
            LuskoMegaTransferGate.Resumed(tag: 7, appData: mine),
            LuskoMegaTransferGate.Resumed(tag: 8, appData: "dash:11111111-2222-3333-4444-555555555555"),
            LuskoMegaTransferGate.Resumed(tag: 9, appData: nil),
            LuskoMegaTransferGate.Resumed(tag: 10, appData: "mixer:not-a-uuid"),
        ])
        suite.expect(client.cancelledTags == [7], "\(name): only the resumed mixer: transfer is cancelled: got \(client.cancelledTags)")
        _ = done.wait(timeout: .now() + 3)
        suite.expect(finished.value && client.startedUploads == 1,
                     "\(name): the upload starts once the gate opens: started=\(client.startedUploads)")
    }

    private static func testGateCancel(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testCancelWhileWaitingForTheGateEndsTheWait"
        let gate = LuskoMegaTransferGate()
        let result = Box<String>("pending")
        let done = DispatchSemaphore(value: 0)
        let task = Task {
            do { try await gate.waitUntilOpen(); result.value = "opened" }
            catch let error as LuskoMegaError { result.value = "\(error)" }
            catch { result.value = "other" }
            done.signal()
        }
        Thread.sleep(forTimeInterval: 0.1)
        task.cancel()
        let finished = done.wait(timeout: .now() + 3) == .success
        suite.expect(finished, "\(name): the cancelled wait returns instead of hanging")
        suite.expect(result.value == "cancelled", "\(name): it throws cancelled: got \(result.value)")
    }

    // MARK: MC4 Keychain

    private static func testKeychainSpec(_ suite: TestSuite) {
        let name = "MegaKeychainSpecTests.testGenericPasswordNotSynchronizableServicePerVariant"
        suite.expect(LuskoMegaKeychainSpec.service(developerBuild: false) == "cloud.noet.lusko.mega",
                     "\(name): release service: got \(LuskoMegaKeychainSpec.service(developerBuild: false))")
        suite.expect(LuskoMegaKeychainSpec.service(developerBuild: true) == "cloud.noet.lusko.dev.mega",
                     "\(name): developer service: got \(LuskoMegaKeychainSpec.service(developerBuild: true))")
        suite.expect(LuskoMegaKeychainSpec.account(forEmail: "  Max@Example.COM ") == "max@example.com",
                     "\(name): the account is the lowercased email")
        let item = LuskoMegaKeychainSpec.newItem(service: "svc", account: "a@b.c", session: "SESSION")
        suite.expect((item[kSecClass as String] as? String) == (kSecClassGenericPassword as String),
                     "\(name): class is generic password")
        suite.expect((item[kSecAttrService as String] as? String) == "svc", "\(name): service is set")
        suite.expect((item[kSecAttrAccount as String] as? String) == "a@b.c", "\(name): account is set")
        suite.expect((item[kSecAttrLabel as String] as? String) == "Lusko — MEGA session", "\(name): label is set")
        suite.expect((item[kSecValueData as String] as? Data) == Data("SESSION".utf8), "\(name): data is the session string")
        let sync = item[kSecAttrSynchronizable as String]
        suite.expect((sync as? Bool) == false, "\(name): never synchronizable: got \(String(describing: sync))")
        let identity = LuskoMegaKeychainSpec.identity(service: "svc", account: "a@b.c")
        suite.expect((identity[kSecAttrSynchronizable as String] as? Bool) == false,
                     "\(name): queries ask for the non-synchronizable item only")
        suite.expect(identity[kSecValueData as String] == nil, "\(name): the identity carries no data")
    }

    private static func testKeychainRoundTrip(_ suite: TestSuite) {
        let name = "MegaKeychainSpecTests.testRealLoginKeychainRoundTrip"
        let store = LuskoKeychainSessionStore(service: "cloud.noet.lusko.test.\(UUID().uuidString)")
        let account = "roundtrip@example.com"
        defer { try? store.delete(account: account) }
        do {
            suite.expect(try store.read(account: account) == nil, "\(name): nothing there at first")
            try store.write("SESSION-ONE", account: account)
            suite.expect(try store.read(account: account) == "SESSION-ONE", "\(name): reads back what was written")
            try store.write("SESSION-TWO", account: account)
            suite.expect(try store.read(account: account) == "SESSION-TWO", "\(name): a second write updates in place")
            try store.delete(account: account)
            suite.expect(try store.read(account: account) == nil, "\(name): gone after delete")
            try store.delete(account: account)
        } catch let error as LuskoKeychainError
                    where error.status == errSecInteractionNotAllowed || error.status == errSecNoDefaultKeychain {
            // A headless session (SSH, launchd) has no unlocked login keychain and
            // cannot show the unlock prompt, so the real store cannot be reached.
            // Every other status still fails the test.
            print("  SKIP \(name): the login keychain is locked or unavailable in this session (status \(error.status))")
            suite.expect(true, "\(name): skipped, no usable login keychain")
        } catch {
            suite.expect(false, "\(name): the real keychain round trip works: \(error)")
        }
    }

    // MARK: Login flow

    private static func testOnlySessionReachesStore(_ suite: TestSuite) {
        let name = "MegaLoginFlowTests.testOnlySessionReachesStore"
        let client = LuskoFakeMegaClient()
        client.password = canaryPassword
        client.pin = canaryCode
        let store = LuskoInMemorySessionStore()
        let lines = Box<[String]>([])
        LuskoCapturePlusLog.tap = { lines.value.append($0) }
        defer { LuskoCapturePlusLog.tap = nil }
        let flow = LuskoMegaLoginFlow(client: client, store: store, cachePath: nil)
        let first = blocking { await flow.signIn(email: "Tester@Example.com", password: canaryPassword, code: nil) }
        let second = blocking { await flow.signIn(email: "Tester@Example.com", password: canaryPassword, code: canaryCode) }
        suite.expect(first == .needsCode, "\(name): without a code MEGA asks for one: got \(first)")
        suite.expect(second == .signedIn(email: "tester@example.com"), "\(name): with the code it signs in: got \(second)")
        suite.expect(store.snapshot == ["tester@example.com": "FAKE-SESSION-TOKEN-1"],
                     "\(name): the store holds exactly the session: got \(store.snapshot)")
        let everything = store.snapshot.values.joined() + store.snapshot.keys.joined()
        suite.expect(!everything.contains(canaryPassword) && !everything.contains(canaryCode),
                     "\(name): neither canary is in the store")
        let encoded = LuskoCapturePlusConfig(json: .object([
            "destinations": .array([.object(["id": .string("m"), "kind": .string("mega"),
                                             "account": .string("tester@example.com")])])]))
        let json = String(data: (try? JSONEncoder().encode(encoded.json)) ?? Data(), encoding: .utf8) ?? ""
        suite.expect(!json.contains(canaryPassword) && !json.contains(canaryCode), "\(name): neither canary is in the encoded config")
        let defaultsDump = "\(UserDefaults.standard.dictionaryRepresentation())"
        suite.expect(!defaultsDump.contains(canaryPassword) && !defaultsDump.contains(canaryCode),
                     "\(name): neither canary is in the defaults domain")
        let logged = lines.value.joined(separator: "\n")
        suite.expect(!logged.isEmpty, "\(name): the flow logged something to check")
        suite.expect(!logged.contains(canaryPassword) && !logged.contains(canaryCode),
                     "\(name): neither canary is in the log lines: \(logged)")
        suite.expect(!logged.contains("tester@example.com"), "\(name): the email is masked in the log: \(logged)")
        suite.expect(LuskoRedaction.registeredSecretCount == 0, "\(name): no secret stays registered after sign-in")
    }

    private static func testMFA(_ suite: TestSuite) {
        let name = "MegaLoginFlowTests.testMFARequiredShowsCodeAndWrongCodeIsWrongCode"
        let client = LuskoFakeMegaClient()
        let store = LuskoInMemorySessionStore()
        let flow = LuskoMegaLoginFlow(client: client, store: store, cachePath: nil)
        let a = blocking { await flow.signIn(email: client.email, password: client.password, code: nil) }
        let b = blocking { await flow.signIn(email: client.email, password: client.password, code: "000000") }
        let c = blocking { await flow.signIn(email: client.email, password: client.password, code: "  ") }
        suite.expect(a == .needsCode, "\(name): -26 asks for a code: got \(a)")
        suite.expect(b == .wrongCode, "\(name): -5 after a code is a wrong code: got \(b)")
        suite.expect(c == .needsCode, "\(name): a blank code is no code: got \(c)")
        suite.expect(store.snapshot.isEmpty, "\(name): nothing is stored while sign-in has not succeeded")
        let d = blocking { await flow.signIn(email: client.email, password: client.password, code: "123456") }
        suite.expect(d == .signedIn(email: "tester@example.com"), "\(name): the right code signs in: got \(d)")
    }

    private static func testWrongPassword(_ suite: TestSuite) {
        let name = "MegaLoginFlowTests.testWrongPasswordStoresNothing"
        let client = LuskoFakeMegaClient()
        let store = LuskoInMemorySessionStore()
        let flow = LuskoMegaLoginFlow(client: client, store: store, cachePath: nil)
        let step = blocking { await flow.signIn(email: client.email, password: "wrong", code: nil) }
        suite.expect(step == .wrongPassword, "\(name): a wrong password is reported as one: got \(step)")
        suite.expect(store.snapshot.isEmpty, "\(name): nothing stored")
        client.networkUp = false
        let offline = blocking { await flow.signIn(email: client.email, password: client.password, code: "123456") }
        suite.expect(offline == .failed(.network), "\(name): offline is reported as no network: got \(offline)")
    }

    private static func testESID(_ suite: TestSuite) {
        let name = "MegaLoginFlowTests.testESIDOnResumeDeletesSessionAndRequiresSignIn"
        let client = LuskoFakeMegaClient()
        let store = LuskoInMemorySessionStore()
        try? store.write(client.sessionToken, account: client.email)
        let flow = LuskoMegaLoginFlow(client: client, store: store, cachePath: nil)
        client.resumeError = .network
        let offline = blocking { await flow.resume(account: client.email) }
        suite.expect(offline == .failure(.network), "\(name): offline resume reports no network: got \(offline)")
        suite.expect(store.snapshot[client.email] == client.sessionToken, "\(name): going offline keeps the session")
        client.resumeError = nil
        client.sessionToken = "SERVER-ROTATED"   // the stored token is now stale: ESID
        let dead = blocking { await flow.resume(account: client.email) }
        suite.expect(dead == .failure(.sessionExpired), "\(name): -15 means signed out: got \(dead)")
        suite.expect(store.snapshot.isEmpty, "\(name): the dead session is deleted: \(store.snapshot)")
        let again = blocking { await flow.resume(account: client.email) }
        suite.expect(again == .failure(.notSignedIn), "\(name): with no item the answer is not-signed-in: got \(again)")
        suite.expect(client.resumeTokens.count == 2, "\(name): the SDK is not asked again without a session: \(client.resumeTokens.count)")
    }

    private static func testSignOut(_ suite: TestSuite) {
        let name = "MegaLoginFlowTests.testSignOutDeletesKeychainItemAndBasePath"
        guard let rig = makeRig(suite, name) else { return }
        try? Data("node-cache".utf8).write(to: rig.cache.appendingPathComponent("megaclient.db"))
        suite.expect(rig.store.snapshot[rig.client.email] != nil, "\(name): signed in, a session is stored")
        blocking { await rig.login.signOut(account: rig.client.email) }
        suite.expect(rig.client.logoutCalls == 1, "\(name): the session is invalidated with MEGA: \(rig.client.logoutCalls)")
        suite.expect(rig.store.snapshot.isEmpty, "\(name): the Keychain item is deleted")
        suite.expect(!FileManager.default.fileExists(atPath: rig.cache.path), "\(name): the SDK cache directory is removed")
        suite.expect(!rig.login.hasStoredSession(account: rig.client.email), "\(name): no stored session is reported")
    }

    // MARK: Config

    private static func testConfigNoSecrets(_ suite: TestSuite) {
        let name = "CapturePlusConfigTests.testEncodedConfigContainsNoCanaryAndNoSecretKeys"
        var config = LuskoCapturePlusConfig()
        config.destinations = [.mega(megaDestination(handle: 123456789, confirmed: true))]
        let text = String(data: (try? JSONEncoder().encode(config.json)) ?? Data(), encoding: .utf8) ?? ""
        suite.expect(text.contains("tester@example.com"), "\(name): the account email is in the config: \(text)")
        suite.expect(!text.contains(canaryPassword) && !text.contains(canaryCode), "\(name): no canary in the config")
        func keys(_ value: LuskoJSONValue) -> [String] {
            switch value {
            case .object(let object): return object.keys.flatMap { [$0] + keys(object[$0]!) }
            case .array(let items): return items.flatMap(keys)
            default: return []
            }
        }
        suite.expect(keys(config.json).count >= 10, "\(name): the walk saw the keys (vacuity guard): got \(keys(config.json).count)")
        let bad = keys(config.json).filter { key in
            let lower = key.lowercased()
            return ["pass", "secret", "session", "token", "code"].contains { lower.contains($0) }
        }
        suite.expect(bad.isEmpty, "\(name): no secret-shaped key in the encoded config: got \(bad)")
    }

    private static func testMegaRoundTrip(_ suite: TestSuite) {
        let name = "CapturePlusConfigTests.testMegaDestinationRoundTripsAndKeepsExtras"
        let source: LuskoJSONValue = .object(["destinations": .array([
            .object(["id": .string("m1"), "kind": .string("mega"), "label": .string("Work"),
                     "account": .string("Max@Example.com"), "folderHandle": .string("281474976710655"),
                     "folderPath": .string("/Shots"), "exportLink": .bool(false), "linkConfirmed": .bool(true),
                     "future": .string("kept")]),
            .object(["id": .string("m2"), "kind": .string("mega"), "account": .string("a@b.co")]),
        ])])
        let config = LuskoCapturePlusConfig(json: source)
        guard config.destinations.count == 2, case .mega(let first) = config.destinations[0],
              case .mega(let second) = config.destinations[1] else {
            suite.expect(false, "\(name): two mega destinations decode: got \(config.destinations)")
            return
        }
        suite.expect(first.account == "max@example.com", "\(name): the account is lowercased: got \(first.account)")
        suite.expect(first.folderHandle == 281474976710655, "\(name): a 48-bit handle survives as text: got \(String(describing: first.folderHandle))")
        suite.expect(first.folderPath == "/Shots" && first.label == "Work", "\(name): path and label")
        suite.expect(first.exportLink == false && first.linkConfirmed == true, "\(name): the two switches")
        suite.expect(first.extras["future"] == .string("kept"), "\(name): unknown keys are kept")
        suite.expect(second.folderHandle == nil && second.folderPath == "/Lusko/Screenshots" && second.exportLink == true
                     && second.linkConfirmed == false && second.label == "MEGA",
                     "\(name): defaults: handle nil, default folder, links on, unconfirmed")
        suite.expect(LuskoCapturePlusConfig(json: config.json) == config, "\(name): encode then decode is the same config")
    }

    private static func testMegaValidate(_ suite: TestSuite) {
        let name = "CapturePlusConfigTests.testValidateRejectsMegaWithoutAccountOrRelativeFolder"
        var config = LuskoCapturePlusConfig()
        config.destinations = [
            .mega(megaDestination(account: "no-at-sign")),
            .mega(LuskoMegaDestination(id: "m2", label: "Rel", account: "a@b.co", folderHandle: nil, folderPath: "Shots")),
            .mega(LuskoMegaDestination(id: "m3", label: "Fine", account: "a@b.co", folderHandle: nil, folderPath: "/Shots")),
        ]
        let problems = config.problems(resolves: { _ in true })
        suite.expect(problems.count == 2, "\(name): exactly the two bad destinations are reported: got \(problems.map(\.scope))")
        suite.expect(problems.allSatisfy { $0.severity == .error }, "\(name): both are errors")
    }

    private static func testUnknownDestination(_ suite: TestSuite) {
        let name = "DestinationTests.testSendRejectsUnknownDestinationId"
        var config = LuskoCapturePlusConfig()
        config.destinations = [.mega(megaDestination()),
                               .local(LuskoLocalDestination(id: "loc", label: "L", path: "/tmp/x", bookmark: nil))]
        suite.expect(LuskoDestinationLookup.resolve(id: "mega-1", in: config)?.id == "mega-1", "\(name): a configured id resolves")
        suite.expect(LuskoDestinationLookup.resolve(id: "loc", in: config)?.kind == .local, "\(name): the local id resolves")
        for bad in ["/tmp/x", "../mega-1", "MEGA-1", "mega-1 ", "", "mega", "/Lusko/Screenshots"] {
            suite.expect(LuskoDestinationLookup.resolve(id: bad, in: config) == nil, "\(name): '\(bad)' is not a configured id")
        }
    }

    // MARK: Send flow

    private static func testAccountBinding(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testRefusesUploadWhenSessionAccountDiffers"
        guard let rig = makeRig(suite, name) else { return }
        let result = send(rig, megaDestination(account: "someone-else@example.com"))
        suite.expect(result.outcome == .failed(.mega(.otherAccount)), "\(name): the send is refused: got \(result.outcome)")
        suite.expect(rig.client.startedUploads == 0 && rig.client.exportedNodes.isEmpty, "\(name): no byte moved and no link was made")
        suite.expect(rig.client.folderPaths == ["/"], "\(name): no folder was created: \(rig.client.folderPaths)")
        let ok = send(rig, megaDestination(account: "tester@example.com"))
        if case .uploaded = ok.outcome {} else { suite.expect(false, "\(name): the matching account uploads: got \(ok.outcome)") }
    }

    private static func testExportGate(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testExportOnlyWhenEnabledAndConfirmed"
        // Switch off: no confirmation asked, no link.
        guard let off = makeRig(suite, name) else { return }
        let asked = Box(0)
        let r1 = send(off, megaDestination(export: false)) { asked.value += 1; return true }
        suite.expect(r1.outcome == .uploaded(folderPath: "/Lusko/Screenshots", link: nil), "\(name): switch off, no link: got \(r1.outcome)")
        suite.expect(off.client.exportedNodes.isEmpty && asked.value == 0, "\(name): switch off: no export, no question")
        // On, first time, declined.
        guard let declined = makeRig(suite, name) else { return }
        let r2 = send(declined, megaDestination(export: true, confirmed: false)) { false }
        suite.expect(r2.outcome == .uploaded(folderPath: "/Lusko/Screenshots", link: nil), "\(name): declined, uploaded without a link: got \(r2.outcome)")
        suite.expect(declined.client.exportedNodes.isEmpty, "\(name): declined: no export")
        suite.expect(r2.updated?.linkConfirmed == false, "\(name): declined: not marked confirmed")
        // On, first time, accepted.
        guard let accepted = makeRig(suite, name) else { return }
        let r3 = send(accepted, megaDestination(export: true, confirmed: false)) { true }
        suite.expect(r3.outcome == .uploaded(folderPath: "/Lusko/Screenshots", link: "https://mega.nz/file/AbCd1234#KeyKey_-9"),
                     "\(name): accepted: the link is returned: got \(r3.outcome)")
        suite.expect(accepted.client.exportedNodes.count == 1, "\(name): accepted: exactly one export")
        suite.expect(r3.updated?.linkConfirmed == true, "\(name): accepted: marked confirmed for next time")
        // On, already confirmed: no question.
        guard let known = makeRig(suite, name) else { return }
        let asked2 = Box(0)
        let r4 = send(known, megaDestination(export: true, confirmed: true)) { asked2.value += 1; return false }
        suite.expect(asked2.value == 0 && known.client.exportedNodes.count == 1, "\(name): confirmed earlier: no question, one export")
        if case .uploaded(_, let link) = r4.outcome { suite.expect(link != nil, "\(name): confirmed earlier: link present") }
    }

    private static func testCancel(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testCancelFiresTokenThrowsCancelledAndNeverExports"
        // A cancel during the transfer.
        guard let held = makeRig(suite, name, configure: { $0.holdUpload = true }) else { return }
        let data = pngData(width: 40, height: 30)
        let destination = megaDestination(export: true, confirmed: true)
        let outcome = Box<OutcomeBox?>(nil)
        let finished = DispatchSemaphore(value: 0)
        let task = Task {
            let result = await held.flow.send(data: data, preferredName: "a.png", destination: destination,
                                              confirmLink: { true }, progress: { _ in })
            outcome.value = OutcomeBox(outcome: result.outcome)
            finished.signal()
        }
        for _ in 0..<200 where held.client.startedUploads == 0 { Thread.sleep(forTimeInterval: 0.01) }
        suite.expect(held.client.startedUploads == 1, "\(name): the held upload started")
        task.cancel()
        suite.expect(finished.wait(timeout: .now() + 3) == .success, "\(name): the send ends after cancel")
        suite.expect(held.client.tokenFired, "\(name): the SDK cancel token fired")
        suite.expect(outcome.value?.outcome == .failed(.mega(.cancelled)), "\(name): the outcome is cancelled: got \(String(describing: outcome.value?.outcome))")
        suite.expect(held.client.exportedNodes.isEmpty, "\(name): no link after a cancel")
        // A cancel that arrives as the transfer completes.
        guard let late = makeRig(suite, name, configure: { $0.holdUpload = true; $0.completeDespiteCancel = true }) else { return }
        let outcome2 = Box<OutcomeBox?>(nil)
        let finished2 = DispatchSemaphore(value: 0)
        let task2 = Task {
            let result = await late.flow.send(data: data, preferredName: "a.png", destination: destination,
                                              confirmLink: { true }, progress: { _ in })
            outcome2.value = OutcomeBox(outcome: result.outcome)
            finished2.signal()
        }
        for _ in 0..<200 where late.client.startedUploads == 0 { Thread.sleep(forTimeInterval: 0.01) }
        task2.cancel()
        suite.expect(finished2.wait(timeout: .now() + 3) == .success, "\(name): the late-cancel send ends")
        suite.expect(outcome2.value?.outcome == .failed(.mega(.cancelled)), "\(name): late cancel: still cancelled: got \(String(describing: outcome2.value?.outcome))")
        suite.expect(late.client.exportedNodes.isEmpty, "\(name): late cancel: the finished upload is never exported")
    }

    private struct OutcomeBox: @unchecked Sendable {
        var outcome: LuskoSendOutcome
    }

    private static func testDefaultFolder(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testDefaultFolderCreatedOnFirstUseAndHandleRemembered"
        guard let rig = makeRig(suite, name) else { return }
        let result = send(rig, megaDestination(handle: nil, export: false))
        suite.expect(rig.client.folderPaths == ["/", "/Lusko", "/Lusko/Screenshots"],
                     "\(name): the default path is created folder by folder: got \(rig.client.folderPaths)")
        suite.expect(result.updated?.folderHandle != nil, "\(name): the handle is remembered for next time")
        suite.expect(result.updated?.folderPath == "/Lusko/Screenshots", "\(name): and the path")
        let handle = result.updated?.folderHandle
        // Second send by handle: nothing new is created.
        let second = send(rig, megaDestination(handle: handle, export: false))
        suite.expect(rig.client.folderPaths.count == 3, "\(name): a known handle creates nothing: \(rig.client.folderPaths)")
        if case .uploaded = second.outcome {} else { suite.expect(false, "\(name): second send works: \(second.outcome)") }
    }

    private static func testGoneFolder(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testGoneFolderIsReportedNotReplaced"
        guard let rig = makeRig(suite, name) else { return }
        rig.client.addFolder(path: "/Lusko/Screenshots")   // a same-named folder exists, with another handle
        let result = send(rig, megaDestination(handle: 999_999))
        suite.expect(result.outcome == .failed(.mega(.folderGone)), "\(name): a deleted folder is gone, not swapped: got \(result.outcome)")
        suite.expect(rig.client.startedUploads == 0, "\(name): nothing uploaded")
    }

    private static func testRemoteNames(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testNeverReusesARemoteFileName"
        guard let rig = makeRig(suite, name) else { return }
        rig.client.addFolder(path: "/Lusko")
        rig.client.addFolder(path: "/Lusko/Screenshots")
        let folder = blocking { try? await rig.client.folder(path: "/Lusko/Screenshots") }
        guard let handle = folder?.handle else { suite.expect(false, "\(name): folder exists"); return }
        rig.client.addFile(named: "Shot.png", inFolder: handle)
        rig.client.addFile(named: "Shot 2.png", inFolder: handle)
        _ = send(rig, megaDestination(handle: handle, export: false), name: "Shot.png")
        suite.expect(rig.client.uploads.map(\.name) == ["Shot 3.png"], "\(name): the next free name is used: got \(rig.client.uploads.map(\.name))")
    }

    private static func testTempCopy(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testTempCopyIsPrivateAndRemovedOnEveryExit"
        guard let ok = makeRig(suite, name) else { return }
        let png = pngData(width: 40, height: 30)
        _ = send(ok, megaDestination(export: false), png: png)
        suite.expect(ok.client.observedModes.count == 1 && ok.client.observedModes[0].file == 0o600
                     && ok.client.observedModes[0].directory == 0o700,
                     "\(name): during the upload the file is 0600 in a 0700 directory: got \(ok.client.observedModes)")
        suite.expect(ok.client.observedBytes == [png.count], "\(name): the whole capture was on disk: got \(ok.client.observedBytes)")
        func leftovers(_ rig: Rig) -> [String] {
            let root = rig.temp.appendingPathComponent("lusko-send")
            return (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        }
        suite.expect(ok.client.uploads.first?.hadThumbnail == true && ok.client.uploads.first?.hadPreview == true,
                     "\(name): a thumbnail and a preview are handed to the client: got \(ok.client.uploads)")
        suite.expect(leftovers(ok).isEmpty, "\(name): nothing left after success: \(leftovers(ok))")
        guard let failing = makeRig(suite, name, configure: { $0.uploadError = .overQuota }) else { return }
        let failed = send(failing, megaDestination(export: false))
        suite.expect(failed.outcome == .failed(.mega(.overQuota)), "\(name): the failure is named: got \(failed.outcome)")
        suite.expect(leftovers(failing).isEmpty, "\(name): nothing left after a failure: \(leftovers(failing))")
    }

    private static func testFailuresAndResume(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testFailuresAreNamedAndSignedOutResumesFromTheSession"
        // Signed out + stored session: the send resumes first.
        guard let rig = makeRig(suite, name, signedIn: false) else { return }
        try? rig.store.write(rig.client.sessionToken, account: rig.client.email)
        let r1 = send(rig, megaDestination(export: false))
        suite.expect(rig.client.resumeTokens == [rig.client.sessionToken], "\(name): the stored session is used: got \(rig.client.resumeTokens)")
        if case .uploaded = r1.outcome {} else { suite.expect(false, "\(name): resumed send uploads: got \(r1.outcome)") }
        // Signed out + nothing stored.
        guard let bare = makeRig(suite, name, signedIn: false) else { return }
        let r2 = send(bare, megaDestination())
        suite.expect(r2.outcome == .failed(.mega(.notSignedIn)), "\(name): no session: sign in again: got \(r2.outcome)")
        // Expired session: item deleted, named.
        guard let stale = makeRig(suite, name, signedIn: false) else { return }
        try? stale.store.write("STALE", account: stale.client.email)
        let r3 = send(stale, megaDestination())
        suite.expect(r3.outcome == .failed(.mega(.sessionExpired)), "\(name): a dead session says so: got \(r3.outcome)")
        suite.expect(stale.store.snapshot.isEmpty, "\(name): and its item is deleted")
        // Offline.
        guard let offline = makeRig(suite, name, signedIn: false) else { return }
        try? offline.store.write(offline.client.sessionToken, account: offline.client.email)
        offline.client.networkUp = false
        let r4 = send(offline, megaDestination())
        suite.expect(r4.outcome == .failed(.mega(.network)), "\(name): offline is no network: got \(r4.outcome)")
        suite.expect(offline.store.snapshot.count == 1, "\(name): offline keeps the session")
        // Named failures from the transfer.
        for (error, text) in [(LuskoMegaError.overQuota, "MEGA storage is full"), (.accountBlocked, "the MEGA account is blocked")] {
            guard let one = makeRig(suite, name, configure: { $0.uploadError = error }) else { return }
            let r = send(one, megaDestination(export: true, confirmed: true))
            suite.expect(r.outcome == .failed(.mega(error)), "\(name): \(error) is reported as itself: got \(r.outcome)")
            suite.expect(LuskoCapturePlusStrings.reason(.mega(error)) == text, "\(name): \(error) reads \(text)")
            suite.expect(one.client.exportedNodes.isEmpty, "\(name): no link after \(error)")
        }
    }

    private static func testSink(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testSinkReportsOutcomeAndUpdatedDestination"
        guard let rig = makeRig(suite, name) else { return }
        let sink = LuskoMegaSink(flow: rig.flow, destination: megaDestination(), confirmLink: { true })
        suite.expect(sink.updatedDestination == nil, "\(name): nothing updated before a send")
        let phases = Box<[LuskoMegaProgress]>([])
        let outcome = blocking {
            await sink.send(data: pngData(width: 40, height: 30), preferredName: "S.png") { phases.value.append($0) }
        }
        suite.expect(outcome == .uploaded(folderPath: "/Lusko/Screenshots", link: "https://mega.nz/file/AbCd1234#KeyKey_-9"),
                     "\(name): the sink returns the outcome: got \(outcome)")
        suite.expect(sink.updatedDestination?.linkConfirmed == true && sink.updatedDestination?.folderHandle != nil,
                     "\(name): and the destination as learned")
        suite.expect(phases.value.first == .connecting && phases.value.contains(.uploading(0.5))
                     && phases.value.contains(.finishing) && phases.value.last == .linking,
                     "\(name): progress runs connecting, uploading, finishing, linking: got \(phases.value)")
        suite.expect(!phases.value.contains(.settling), "\(name): a warm account never reports settling: got \(phases.value)")
    }

    private static func testColdSettling(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testColdSignInShowsFinishingOnMegaAndCancelStaysAvailable"
        let data = pngData(width: 40, height: 30)
        let destination = megaDestination(export: false)
        // Gate closed: the flow says it is settling, uploads nothing, and Cancel ends it.
        guard let cold = makeRig(suite, name, signedIn: false, settleAfter: 0.05, configure: { $0.opensGateOnSignIn = false }) else { return }
        _ = blocking { await cold.login.signIn(email: cold.client.email, password: cold.client.password, code: cold.client.pin) }
        let phases = Box<[LuskoMegaProgress]>([])
        let outcome = Box<OutcomeBox?>(nil)
        let ended = DispatchSemaphore(value: 0)
        let task = Task {
            let r = await cold.flow.send(data: data, preferredName: "a.png", destination: destination,
                                         confirmLink: { true }, progress: { phases.value.append($0) })
            outcome.value = OutcomeBox(outcome: r.outcome)
            ended.signal()
        }
        for _ in 0..<300 where !phases.value.contains(.settling) { Thread.sleep(forTimeInterval: 0.01) }
        suite.expect(phases.value.contains(.settling), "\(name): the cold wait is reported as settling: got \(phases.value)")
        suite.expect(cold.client.startedUploads == 0, "\(name): nothing is uploaded while settling")
        task.cancel()
        suite.expect(ended.wait(timeout: .now() + 3) == .success, "\(name): Cancel ends the wait")
        suite.expect(outcome.value?.outcome == .failed(.mega(.cancelled)), "\(name): and it is cancelled: got \(String(describing: outcome.value?.outcome))")
        // Gate opens later: the send completes and the phases run in order.
        guard let late = makeRig(suite, name, signedIn: false, settleAfter: 0.05, configure: { $0.opensGateOnSignIn = false }) else { return }
        _ = blocking { await late.login.signIn(email: late.client.email, password: late.client.password, code: late.client.pin) }
        let latePhases = Box<[LuskoMegaProgress]>([])
        let lateOutcome = Box<OutcomeBox?>(nil)
        let lateEnded = DispatchSemaphore(value: 0)
        _ = Task {
            let r = await late.flow.send(data: data, preferredName: "a.png", destination: destination,
                                         confirmLink: { true }, progress: { latePhases.value.append($0) })
            lateOutcome.value = OutcomeBox(outcome: r.outcome)
            lateEnded.signal()
        }
        for _ in 0..<300 where !latePhases.value.contains(.settling) { Thread.sleep(forTimeInterval: 0.01) }
        late.client.simulateNodesCurrent(resumed: [])
        suite.expect(lateEnded.wait(timeout: .now() + 3) == .success, "\(name): the send finishes once MEGA settles")
        if case .uploaded? = lateOutcome.value?.outcome {} else {
            suite.expect(false, "\(name): and uploads: got \(String(describing: lateOutcome.value?.outcome))")
        }
        let settledAt = latePhases.value.firstIndex(of: .settling)
        let uploadedAt = latePhases.value.firstIndex(of: .uploading(0.5))
        suite.expect(settledAt != nil && uploadedAt != nil && settledAt! < uploadedAt!,
                     "\(name): settling comes before uploading: got \(latePhases.value)")
        suite.expect(latePhases.value.filter { $0 == .settling }.count == 1, "\(name): it is reported once")
    }

    private static func testSlowFolder(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testSlowFolderCreationIsReportedAsSettlingAndFastStepsAreNot"
        let data = pngData(width: 40, height: 30)
        // MEGA holds the first node change after a cold sign-in: createFolder is slow.
        guard let slow = makeRig(suite, name, settleAfter: 0.05, configure: { $0.createFolderDelay = 0.3 }) else { return }
        let phases = Box<[LuskoMegaProgress]>([])
        let result = send(slow, megaDestination(handle: nil, export: false), png: data, progress: { phases.value.append($0) })
        if case .uploaded = result.outcome {} else { suite.expect(false, "\(name): the slow send still uploads: got \(result.outcome)") }
        suite.expect(phases.value.contains(.settling), "\(name): a slow createFolder is reported as settling: got \(phases.value)")
        let settleIndex = phases.value.firstIndex(of: .settling)
        let uploadIndex = phases.value.firstIndex(of: .uploading(0.5))
        suite.expect(settleIndex != nil && uploadIndex != nil && settleIndex! < uploadIndex!, "\(name): and before the first byte")
        // Fast steps never say it.
        guard let fast = makeRig(suite, name, settleAfter: 5) else { return }
        let fastPhases = Box<[LuskoMegaProgress]>([])
        _ = send(fast, megaDestination(handle: nil, export: false), png: data, progress: { fastPhases.value.append($0) })
        suite.expect(!fastPhases.value.contains(.settling), "\(name): fast steps do not report settling: got \(fastPhases.value)")
        // Cancel while the folder is being created ends the send and uploads nothing.
        guard let held = makeRig(suite, name, settleAfter: 0.05, configure: { $0.createFolderDelay = 1.0 }) else { return }
        let outcome = Box<OutcomeBox?>(nil)
        let ended = DispatchSemaphore(value: 0)
        let task = Task {
            let r = await held.flow.send(data: data, preferredName: "a.png", destination: megaDestination(handle: nil, export: false),
                                         confirmLink: { true }, progress: { _ in })
            outcome.value = OutcomeBox(outcome: r.outcome)
            ended.signal()
        }
        Thread.sleep(forTimeInterval: 0.15)
        task.cancel()
        suite.expect(ended.wait(timeout: .now() + 5) == .success, "\(name): Cancel during createFolder ends the send")
        suite.expect(outcome.value?.outcome == .failed(.mega(.cancelled)), "\(name): as cancelled: got \(String(describing: outcome.value?.outcome))")
        suite.expect(held.client.startedUploads == 0, "\(name): nothing was uploaded")
    }

    private static func testInvalidLinkRefused(_ suite: TestSuite) {
        let name = "MegaUploadPlanTests.testInvalidLinkFromMegaIsRefused"
        guard let rig = makeRig(suite, name, configure: { $0.linkToReturn = "https://evil.example/file/AbCd1234#Key" }) else { return }
        let result = send(rig, megaDestination(export: true, confirmed: true))
        suite.expect(result.outcome == .failed(.mega(.linkInvalid)), "\(name): a non-MEGA link is never returned: got \(result.outcome)")
    }

    // MARK: Thumbnails

    private static func testThumbnails(_ suite: TestSuite) {
        let name = "MegaThumbnailTests.testThumbnailIs120SquareAndPreviewKeepsAspect"
        guard let pair = LuskoMegaThumbnails.make(from: pngData(width: 2000, height: 1000)) else {
            suite.expect(false, "\(name): a PNG yields thumbnails")
            return
        }
        let thumb = dimensions(of: pair.thumbnail)
        let preview = dimensions(of: pair.preview)
        suite.expect(thumb?.0 == 120 && thumb?.1 == 120, "\(name): the thumbnail is 120x120: got \(String(describing: thumb))")
        suite.expect(preview?.0 == 1000 && preview?.1 == 500, "\(name): the preview is 1000x500: got \(String(describing: preview))")
        suite.expect(pair.thumbnail.prefix(2) == Data([0xFF, 0xD8]) && pair.preview.prefix(2) == Data([0xFF, 0xD8]),
                     "\(name): both are JPEG")
        suite.expect(LuskoMegaThumbnails.make(from: Data("not an image".utf8)) == nil, "\(name): non-image data yields nothing")
    }

    // MARK: MC16 factory

    private static func testFactory(_ suite: TestSuite) {
        let name = "MegaFactoryTests.testUnavailableClientWhenSdkNotLinked"
        suite.expect(LuskoMegaClientFactory.sdkLinked == false, "\(name): the test binary does not link the SDK")
        let client = LuskoMegaClientFactory.make(basePath: URL(fileURLWithPath: "/nonexistent"), userAgent: "t")
        suite.expect(client is LuskoUnavailableMegaClient, "\(name): the unavailable client is returned: got \(type(of: client))")
        let bounded = blocking(seconds: 10) { () -> [Bool] in
            var all: [Bool] = []
            func threw<T>(_ body: () async throws -> T) async -> Bool {
                do { _ = try await body(); return false } catch { return (error as? LuskoMegaError) == .sdkNotLinked }
            }
            all.append(await threw { try await client.login(email: "a@b.co", password: "x", pin: nil) })
            all.append(await threw { try await client.resume(sessionToken: "x") })
            all.append(await threw { try await client.rootFolder() })
            all.append(await threw { try await client.childFolders(of: 1) })
            all.append(await threw { try await client.folder(handle: 1) })
            all.append(await threw { try await client.folder(path: "/") })
            all.append(await threw { try await client.createFolder(named: "x", in: 1) })
            all.append(await threw { try await client.fileExists(named: "x", in: 1) })
            all.append(await threw { try await client.exportLink(node: 1) })
            all.append(await threw {
                try await client.upload(LuskoMegaUploadRequest(id: UUID(), localFile: URL(fileURLWithPath: "/dev/null"),
                                                               fileName: "a", parent: 1, thumbnail: nil, preview: nil)) { _ in }
            })
            return all
        }
        suite.expect(bounded != nil, "\(name): every call answers promptly (none waits forever)")
        let results = bounded ?? []
        suite.expect(results.count == 10 && results.allSatisfy { $0 }, "\(name): every call answers sdkNotLinked: got \(results)")
        let accountEmail = blocking { await client.accountEmail() }
        suite.expect(accountEmail == nil, "\(name): nobody is signed in")
        let store = LuskoInMemorySessionStore()
        let flow = LuskoMegaLoginFlow(client: client, store: store, cachePath: nil)
        let step = blocking { await flow.signIn(email: "a@b.co", password: "x", code: nil) }
        suite.expect(step == .failed(.sdkNotLinked), "\(name): sign-in says the build lacks MEGA: got \(step)")
        suite.expect(LuskoCapturePlusStrings.reason(.mega(.sdkNotLinked)) == "this build does not include MEGA",
                     "\(name): the user-facing text names the cause")
        suite.expect(LuskoCapturePlusStrings.megaNotInBuild == "This build does not include MEGA", "\(name): settings text")
    }
}
