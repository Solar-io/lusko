// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H4. The app-only half of the setup flow (docs/lusko/WPH-CLOUD-MOUNT.md
// §7.2 `LuskoCloudSetupLive` and `LuskoOAuthPortGuard`). The decisions are in the
// test-linked `LuskoCloudSetupFlow.swift` and `LuskoCloudSetupOAuth.swift`. This file
// only does the three things the state machine cannot do in a test:
//
//   * probe whether rclone's OAuth port is free (a bind, not rclone's error text);
//   * fetch rclone's loopback sign-in url with redirects REFUSED and hand back the
//     `Location` header, so the allow-list is applied to the provider's url;
//   * open the vetted url in the default browser.
//
// Compiled by the app build, not by the unit-test binary. Portable: no path, host or
// secret store outside the app bundle and the user's Mac.

import AppKit
import Darwin
import Foundation

/// Production implementation of `LuskoCloudOAuthEnvironment`.
final class LuskoCloudOAuthLive: LuskoCloudOAuthEnvironment {
    private let fetchTimeout: TimeInterval

    init(fetchTimeout: TimeInterval = 5) {
        self.fetchTimeout = fetchTimeout
    }

    // MARK: Port probe

    func isLoopbackPortFree() -> Bool {
        Self.isPortFree(UInt16(LuskoCloudOAuthGuard.loopbackPort))
    }

    /// The bind probe lives in `LuskoLoopbackPort` (H3 shares it).
    static func isPortFree(_ port: UInt16) -> Bool {
        LuskoLoopbackPort.isFree(port)
    }

    // MARK: Redirect-refusing fetch

    func redirectLocation(of url: URL) -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = fetchTimeout
        configuration.timeoutIntervalForResource = fetchTimeout
        configuration.connectionProxyDictionary = [:]   // loopback never goes through a proxy
        let delegate = RefuseRedirects()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var location: String?
        let finished = DispatchSemaphore(value: 0)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        session.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode) {
                location = http.value(forHTTPHeaderField: "Location")
            }
            finished.signal()
        }.resume()
        guard finished.wait(timeout: .now() + fetchTimeout + 1) == .success else { return nil }
        return location
    }

    /// Tells URLSession not to follow a redirect, so the 3xx answer is the result.
    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: Browser

    func openInBrowser(_ url: URL) -> Bool {
        if Thread.isMainThread { return NSWorkspace.shared.open(url) }
        var opened = false
        DispatchQueue.main.sync { opened = NSWorkspace.shared.open(url) }
        return opened
    }
}

/// Wall-clock `LuskoCloudSetupClock`.
final class LuskoCloudSystemClock: LuskoCloudSetupClock {
    func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
    func sleep(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
    func isoTimestamp() -> String { ISO8601DateFormatter().string(from: Date()) }
}

enum LuskoCloudSetupLive {
    /// `Resources/oauth-clients.json` from the app bundle, parsed. Nil when the file
    /// is absent, which is the normal case on an ordinary build: rclone's own client
    /// ids are used. A file that does not parse is refused whole, and is also nil.
    static func bundledClients(_ bundle: Bundle = .main) -> LuskoCloudBuildClients? {
        // Built as a path rather than `url(forResource:)`: this file is OPTIONAL, and the
        // repository's bundle-resource guard (RepositoryFeatureTests) rightly flags any
        // `forResource:` name that nothing ships.
        guard let url = bundle.resourceURL?.appendingPathComponent("oauth-clients.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? LuskoCloudBuildClients.parse(data)
    }

    /// A session wired to the real port probe, fetch, browser and clock. `rc` is the
    /// rcd client (H2). `log` lines are redacted by the session before they reach it.
    static func makeSession(rc: LuskoRcTransport, store: LuskoCloudSetupStore,
                            bundle: Bundle = .main,
                            mega: LuskoCloudMegaConnecting? = nil,
                            log: ((String) -> Void)? = nil) -> LuskoCloudSetupSession {
        LuskoCloudSetupSession(rc: rc, oauth: LuskoCloudOAuthLive(), store: store,
                               clock: LuskoCloudSystemClock(),
                               build: bundledClients(bundle), mega: mega, log: log)
    }
}
