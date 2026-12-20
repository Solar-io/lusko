// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2 (docs/lusko/WPH-MEGA-MOUNT.md §10.7). One bounded Depth-1 PROPFIND against the SDK's
// WebDAV server. It gives a folder listing a deadline and reports the outcome through
// `LuskoMegaWebDavListing`, so a folder over the listing cap becomes `.folderTooLarge`, not a hang.
//
// PURE (Foundation only). The URL carries the root handle, so it is never logged and never put
// in an error message. The mount engine runs it on the root at every start (WP-H M3), and the listing guard answers 507 for any folder past the cap.

import Foundation

final class LuskoMegaWebDavProbe: @unchecked Sendable {
    /// Extra protocol classes, for tests (a stub `URLProtocol`). Empty in the app.
    private let protocolClasses: [AnyClass]

    init(protocolClasses: [AnyClass] = []) {
        self.protocolClasses = protocolClasses
    }

    /// Runs one listing of `url` (a folder's WebDAV URL) with a deadline of `timeout` seconds.
    /// The deadline is both idle time and total time, so a trickling body cannot outlive it.
    func listFolder(at url: URL,
                    timeout: TimeInterval = LuskoMegaWebDavListing.timeoutSeconds) async -> LuskoMegaWebDavListing.Outcome {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.protocolClasses = protocolClasses
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil

        let collector = ListingCollector()
        let session = URLSession(configuration: configuration, delegate: collector, delegateQueue: nil)
        let probe: LuskoMegaWebDavListing.Probe = await withCheckedContinuation { continuation in
            collector.begin(continuation: continuation, session: session)
            session.dataTask(with: request).resume()
        }
        return LuskoMegaWebDavListing.classify(probe)
    }
}

/// Collects one PROPFIND response. Resumes its continuation exactly once.
private final class ListingCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<LuskoMegaWebDavListing.Probe, Never>?
    private var session: URLSession?
    private var status: Int?
    private var body = Data()

    func begin(continuation: CheckedContinuation<LuskoMegaWebDavListing.Probe, Never>, session: URLSession) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = continuation
        self.session = session
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); body.append(data); lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, probe, owner): (CheckedContinuation<LuskoMegaWebDavListing.Probe, Never>?,
                                           LuskoMegaWebDavListing.Probe?, URLSession?) = {
            lock.lock(); defer { lock.unlock() }
            let taken = self.continuation
            self.continuation = nil
            let owner = self.session
            self.session = nil
            guard taken != nil else { return (nil, nil, owner) }
            let timedOut = (error as? URLError)?.code == .timedOut
            return (taken, LuskoMegaWebDavListing.Probe(status: status,
                                                        bytesReceived: body.count,
                                                        entries: LuskoMegaWebDavListing.countResponses(in: body),
                                                        timedOut: timedOut), owner)
        }()
        owner?.finishTasksAndInvalidate()
        if let continuation, let probe { continuation.resume(returning: probe) }
    }
}
