// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The live side of the playlist feed: one ephemeral URLSession with short timeouts, no cookies, a
// redirect guard that refuses any target outside the configured feed's host and folder, and a body read under a
// byte limit so an oversized response is never held. APP-ONLY (Live/ is not in the test build); the rules it
// applies are `LuskoPlayerFeedParser.isFeedURL` and `LuskoPlayerBoundedBody`, which are tested.

import Foundation

struct LuskoPlayerFeedFetcher: LuskoPlayerFeedFetching {
    let scope: LuskoPlayerFeedScope

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 25
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: LuskoPlayerFeedRedirectGuard(scope: scope), delegateQueue: nil)
    }

    func fetch(_ url: URL, maxBytes: Int) async throws -> Data {
        guard LuskoPlayerFeedParser.isFeedURL(url, scope: scope) else { throw LuskoPlayerFeedFailure.refusedURL }
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw LuskoPlayerFeedFailure.badStatus }
            if http.expectedContentLength > Int64(maxBytes) { throw LuskoPlayerFeedFailure.tooLarge }
            var body = LuskoPlayerBoundedBody(limit: maxBytes)
            for try await byte in bytes {
                guard body.append(byte) else { throw LuskoPlayerFeedFailure.tooLarge }
            }
            return body.data
        } catch let failure as LuskoPlayerFeedFailure {
            throw failure
        } catch {
            throw LuskoPlayerFeedFailure.offline
        }
    }
}

/// Refuses any redirect whose target is not a feed URL.
final class LuskoPlayerFeedRedirectGuard: NSObject, URLSessionTaskDelegate {
    private let scope: LuskoPlayerFeedScope

    init(scope: LuskoPlayerFeedScope) { self.scope = scope }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = request.url.map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } ?? false
        completionHandler(allowed ? request : nil)
    }
}
