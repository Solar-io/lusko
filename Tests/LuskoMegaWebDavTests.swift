// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2 (docs/lusko/WPH-MEGA-MOUNT.md §3.3, §4, §10.7): the WebDAV server seam. The live
// conformance needs the SDK, so the tests cover the pure logic (loopback URL rewriting, transfer
// bookkeeping, the bounded listing classification) and the fake server. The bounded PROPFIND is
// run through a stub `URLProtocol`, so a stalled 2 MiB body is reproduced without a network.
// Every expectation is a hardcoded value.

import Foundation

enum LuskoMegaWebDavTests {
    /// A fixture port for the URL cases. It is never bound: the URLs are only parsed or stubbed.
    private static let fixturePort: UInt16 = 53_123

    static func run(_ suite: TestSuite) {
        suite.run("MegaWebDavURLTests.testIPv6LoopbackBecomesLocalhostOnTheSamePort") { testLoopbackRewrite(suite) }
        suite.run("MegaWebDavURLTests.testRefusesNonLoopbackWrongPortAndCredentials") { testLoopbackRefusals(suite) }
        suite.run("MegaWebDavURLTests.testPortComesFromTheLinkOnly") { testPortFromLink(suite) }
        suite.run("MegaWebDavTallyTests.testInFlightPutsCountStartsAndFinishesOnce") { testTallyPuts(suite) }
        suite.run("MegaWebDavTallyTests.testQuotaAndBlockedFinishesSurfaceWithTheirDirection") { testTallyFinishErrors(suite) }
        suite.run("MegaWebDavTallyTests.testTemporaryErrorsSurfaceOnlyWhenTheyEndTheAttempt") { testTallyTemporary(suite) }
        suite.run("MegaWebDavListingTests.testStalledLargeBodyIsFolderTooLargeNotAHang") { testStalledLarge(suite) }
        suite.run("MegaWebDavListingTests.testSmallStallIsATimeoutAndCompleteAnswersList") { testClassifyOthers(suite) }
        suite.run("MegaWebDavListingTests.testCountsOpeningResponseTagsOnly") { testCountResponses(suite) }
        suite.run("MegaWebDavProbeTests.testStalledListingOverTheCapIsFolderTooLarge") { testProbeStalled(suite) }
        suite.run("MegaWebDavProbeTests.testCompleteListingCountsEntriesAndOtherStatusesFail") { testProbeComplete(suite) }
        suite.run("MegaWebDavFakeTests.testStartReturnsPortRootIsLocalhostAndStopClearsIt") { testFakeLifecycle(suite) }
        suite.run("MegaWebDavFakeTests.testPortInUseAndSdkNotLinkedFailTheStart") { testFakeFailures(suite) }
        suite.run("MegaWebDavFakeTests.testTransferErrorsReachTheStream") { testFakeErrors(suite) }
    }

    // MARK: Helpers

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

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// `http://<host>:<fixturePort><path>`, built here so the fixture port is named once.
    private static func link(_ host: String, _ path: String = "/HANDLE", port: UInt16? = nil) -> String {
        "http://\(host):\(port ?? fixturePort)\(path)"
    }

    // MARK: URL

    private static func testLoopbackRewrite(_ suite: TestSuite) {
        let name = "MegaWebDavURLTests.testIPv6LoopbackBecomesLocalhostOnTheSamePort"
        let rewritten = LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link("[::1]"), port: fixturePort)
        suite.expect(rewritten?.absoluteString == link("localhost"),
                     "\(name): the SDK's [::1] link is dialable by rclone: got \(String(describing: rewritten))")
        let v4 = LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link("127.0.0.1"), port: fixturePort)
        suite.expect(v4?.absoluteString == link("localhost"),
                     "\(name): an IPv4 loopback link is normalised the same way: got \(String(describing: v4))")
    }

    private static func testLoopbackRefusals(_ suite: TestSuite) {
        let name = "MegaWebDavURLTests.testRefusesNonLoopbackWrongPortAndCredentials"
        suite.expect(LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link("example.com"), port: fixturePort) == nil,
                     "\(name): a public host is refused")
        suite.expect(LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link("[::1]", port: fixturePort &+ 1), port: fixturePort) == nil,
                     "\(name): a link on another port is refused")
        suite.expect(LuskoMegaWebDavURL.rcloneURL(fromSDKLink: "https" + link("[::1]").dropFirst(4), port: fixturePort) == nil,
                     "\(name): a non-http scheme is refused")
        suite.expect(LuskoMegaWebDavURL.rcloneURL(fromSDKLink: "http://user:pw@[::1]:\(fixturePort)/HANDLE", port: fixturePort) == nil,
                     "\(name): a link with credentials is refused")
        suite.expect(LuskoMegaWebDavURL.rcloneURL(fromSDKLink: "not a url", port: fixturePort) == nil,
                     "\(name): garbage is refused")
    }

    private static func testPortFromLink(_ suite: TestSuite) {
        let name = "MegaWebDavURLTests.testPortComesFromTheLinkOnly"
        suite.expect(LuskoMegaWebDavURL.port(fromSDKLink: link("[::1]")) == fixturePort, "\(name): the bound port is read back")
        suite.expect(LuskoMegaWebDavURL.port(fromSDKLink: "http://[::1]/HANDLE") == nil, "\(name): a link without a port gives none")
        suite.expect(LuskoMegaWebDavURL.port(fromSDKLink: link("[::1]", port: 0)) == nil, "\(name): port zero is not a bound port")
    }

    // MARK: Tally

    private static func testTallyPuts(_ suite: TestSuite) {
        let name = "MegaWebDavTallyTests.testInFlightPutsCountStartsAndFinishesOnce"
        var tally = LuskoMegaWebDavTally()
        tally.apply(.started(tag: 1, isUpload: true))
        tally.apply(.started(tag: 2, isUpload: true))
        tally.apply(.started(tag: 3, isUpload: false))
        suite.expect(tally.inFlightPuts == 2, "\(name): two PUTs are in flight, the GET is not counted: got \(tally.inFlightPuts)")
        tally.apply(.finished(tag: 1, isUpload: true, code: 0))
        suite.expect(tally.inFlightPuts == 1, "\(name): a finished PUT leaves the count: got \(tally.inFlightPuts)")
        tally.apply(.finished(tag: 1, isUpload: true, code: 0))
        suite.expect(tally.inFlightPuts == 1, "\(name): a second finish for the same tag changes nothing: got \(tally.inFlightPuts)")
        let cancelled = tally.apply(.finished(tag: 2, isUpload: true, code: LuskoMegaWebDavTally.eIncomplete))
        suite.expect(tally.inFlightPuts == 0, "\(name): a cancelled PUT also leaves the count: got \(tally.inFlightPuts)")
        suite.expect(cancelled == nil, "\(name): a cancellation is not surfaced as a failure")
    }

    private static func testTallyFinishErrors(_ suite: TestSuite) {
        let name = "MegaWebDavTallyTests.testQuotaAndBlockedFinishesSurfaceWithTheirDirection"
        var tally = LuskoMegaWebDavTally()
        let download = tally.apply(.finished(tag: 5, isUpload: false, code: -17))
        suite.expect(download == LuskoMegaWebDavTransferError(error: .overQuota, direction: .download),
                     "\(name): a download that hits transfer quota surfaces: got \(String(describing: download))")
        let upload = tally.apply(.finished(tag: 6, isUpload: true, code: -16))
        suite.expect(upload == LuskoMegaWebDavTransferError(error: .accountBlocked, direction: .upload),
                     "\(name): a blocked upload surfaces: got \(String(describing: upload))")
        suite.expect(tally.apply(.finished(tag: 7, isUpload: true, code: 0)) == nil, "\(name): success surfaces nothing")
    }

    private static func testTallyTemporary(_ suite: TestSuite) {
        let name = "MegaWebDavTallyTests.testTemporaryErrorsSurfaceOnlyWhenTheyEndTheAttempt"
        var tally = LuskoMegaWebDavTally()
        let quota = tally.apply(.temporaryError(tag: 1, isUpload: true, code: -17))
        suite.expect(quota == LuskoMegaWebDavTransferError(error: .overQuota, direction: .upload),
                     "\(name): an over-quota temporary error surfaces: got \(String(describing: quota))")
        suite.expect(tally.apply(.temporaryError(tag: 2, isUpload: true, code: -3)) == nil,
                     "\(name): EAGAIN is the SDK's own retry and surfaces nothing")
    }

    // MARK: Listing

    private static func testStalledLarge(_ suite: TestSuite) {
        let name = "MegaWebDavListingTests.testStalledLargeBodyIsFolderTooLargeNotAHang"
        let outcome = LuskoMegaWebDavListing.classify(.init(status: 207, bytesReceived: 2_097_035, entries: 0, timedOut: true))
        suite.expect(outcome == .folderTooLarge, "\(name): the M0b stall point is folderTooLarge: got \(outcome)")
        suite.expect(LuskoMegaWebDavListing.streamingCapBytes == 2_097_152, "\(name): the cap is the measured 2 MiB")
    }

    private static func testClassifyOthers(_ suite: TestSuite) {
        let name = "MegaWebDavListingTests.testSmallStallIsATimeoutAndCompleteAnswersList"
        let small = LuskoMegaWebDavListing.classify(.init(status: 207, bytesReceived: 43_504, entries: 99, timedOut: true))
        suite.expect(small == .timedOut, "\(name): a stall on a small body is a plain timeout: got \(small)")
        let listed = LuskoMegaWebDavListing.classify(.init(status: 207, bytesReceived: 43_504, entries: 99, timedOut: false))
        suite.expect(listed == .listed(entries: 99), "\(name): a complete 207 lists its entries: got \(listed)")
        let refused = LuskoMegaWebDavListing.classify(.init(status: 500, bytesReceived: 0, entries: 0, timedOut: false))
        suite.expect(refused == .failed(status: 500), "\(name): a 500 is a failure, not a listing: got \(refused)")
        let silent = LuskoMegaWebDavListing.classify(.init(status: nil, bytesReceived: 0, entries: 0, timedOut: false))
        suite.expect(silent == .transportError, "\(name): no status and no timeout is a transport error: got \(silent)")
    }

    private static func testCountResponses(_ suite: TestSuite) {
        let name = "MegaWebDavListingTests.testCountsOpeningResponseTagsOnly"
        let body = """
        <?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/a</D:href></D:response>\
        <D:response><D:href>/b</D:href></D:response><response><href>/c</href></response>\
        <D:responsedescription>x</D:responsedescription></D:multistatus>
        """
        let count = LuskoMegaWebDavListing.countResponses(in: Data(body.utf8))
        suite.expect(count == 3, "\(name): three opening response tags count, closing tags and responsedescription do not: got \(count)")
    }

    // MARK: Probe (stub URLProtocol)

    private static func testProbeStalled(_ suite: TestSuite) {
        let name = "MegaWebDavProbeTests.testStalledListingOverTheCapIsFolderTooLarge"
        StubListing.set(status: 207, body: Data(repeating: 0x20, count: 2_097_035), fail: .timedOut)
        let probe = LuskoMegaWebDavProbe(protocolClasses: [StubListing.self])
        let url = URL(string: link("localhost"))!
        let outcome = blocking { await probe.listFolder(at: url, timeout: 5) }
        suite.expect(outcome == .folderTooLarge, "\(name): the stalled body is reported as too large: got \(outcome)")
    }

    private static func testProbeComplete(_ suite: TestSuite) {
        let name = "MegaWebDavProbeTests.testCompleteListingCountsEntriesAndOtherStatusesFail"
        let url = URL(string: link("localhost"))!
        let probe = LuskoMegaWebDavProbe(protocolClasses: [StubListing.self])
        let two = "<d:multistatus><d:response/><d:response/></d:multistatus>"
        StubListing.set(status: 207, body: Data(two.utf8), fail: nil)
        let listed = blocking { await probe.listFolder(at: url, timeout: 5) }
        suite.expect(listed == .listed(entries: 2), "\(name): a complete listing counts its children: got \(listed)")
        StubListing.set(status: 403, body: Data(), fail: nil)
        let denied = blocking { await probe.listFolder(at: url, timeout: 5) }
        suite.expect(denied == .failed(status: 403), "\(name): a 403 is a failure: got \(denied)")
    }

    // MARK: Fake server

    private static func testFakeLifecycle(_ suite: TestSuite) {
        let name = "MegaWebDavFakeTests.testStartReturnsPortRootIsLocalhostAndStopClearsIt"
        let server = LuskoFakeMegaWebDavServer()
        let bound = blocking { try? await server.start(port: 0) }
        suite.expect(bound == LuskoFakeMegaWebDavServer.osAssignedPort, "\(name): port 0 gets the OS-assigned port: got \(String(describing: bound))")
        let root = blocking { await server.rootURL() }
        suite.expect(root?.absoluteString == "http://localhost:\(LuskoFakeMegaWebDavServer.osAssignedPort)/FAKE-ROOT-HANDLE",
                     "\(name): the root is the localhost form: got \(String(describing: root))")
        let again = blocking { try? await server.start(port: 0) }
        suite.expect(again == bound, "\(name): a running server answers with its port again")
        blocking { await server.stop() }
        suite.expect(blocking { await server.rootURL() } == nil, "\(name): nothing is served after stop")
        suite.expect(server.stopCalls == 1, "\(name): stop is counted once: got \(server.stopCalls)")
    }

    private static func testFakeFailures(_ suite: TestSuite) {
        let name = "MegaWebDavFakeTests.testPortInUseAndSdkNotLinkedFailTheStart"
        let busy = LuskoFakeMegaWebDavServer()
        busy.portInUse = fixturePort
        let refused = blocking { () -> LuskoMegaError? in
            do { _ = try await busy.start(port: fixturePort); return nil } catch { return error as? LuskoMegaError }
        }
        suite.expect(refused == .network, "\(name): a taken port fails with a network reason: got \(String(describing: refused))")
        let unlinked = LuskoFakeMegaWebDavServer()
        unlinked.startError = .sdkNotLinked
        let missing = blocking { () -> LuskoMegaError? in
            do { _ = try await unlinked.start(port: 0); return nil } catch { return error as? LuskoMegaError }
        }
        suite.expect(missing == .sdkNotLinked, "\(name): a build without the SDK says so: got \(String(describing: missing))")
    }

    private static func testFakeErrors(_ suite: TestSuite) {
        let name = "MegaWebDavFakeTests.testTransferErrorsReachTheStream"
        let server = LuskoFakeMegaWebDavServer()
        let expected = LuskoMegaWebDavTransferError(error: .sessionExpired, direction: .upload)
        server.emit(expected)
        let received = blocking { () -> LuskoMegaWebDavTransferError? in
            var iterator = server.transferErrors.makeAsyncIterator()
            return await iterator.next()
        }
        suite.expect(received == expected, "\(name): the emitted failure is delivered: got \(String(describing: received))")
    }
}

/// Answers every request with a fixed status and body, then optionally fails the load the way
/// URLSession does on a stalled connection. Scripts are set per test, before the probe runs.
private final class StubListing: URLProtocol {
    private static let lock = NSLock()
    private static var script: (status: Int, body: Data, fail: URLError.Code?) = (200, Data(), nil)

    static func set(status: Int, body: Data, fail: URLError.Code?) {
        lock.lock(); defer { lock.unlock() }
        script = (status, body, fail)
    }

    private static func current() -> (status: Int, body: Data, fail: URLError.Code?) {
        lock.lock(); defer { lock.unlock() }
        return script
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let current = Self.current()
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: current.status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !current.body.isEmpty { client?.urlProtocol(self, didLoad: current.body) }
        if let code = current.fail {
            // A stalled connection: the bytes arrive, then the idle timer fires. The delay lets URLSession
            // deliver the body first, as it does on a real stall (an immediate error can overtake it).
            let client = self.client
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in
                client?.urlProtocol(self, didFailWithError: URLError(code))
            }
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
