// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). The HTTP layer under the three HTTP
// providers: an ephemeral URLSession (no cookies, no cache, no credential storage), timeouts, and the
// error mapping that keeps a key out of every message. Test-linked; tests inject URLProtocol classes.
//
// NO SESSION EXISTS UNTIL THE FIRST REQUEST: `LuskoAIURLSessionTransport` builds its URLSession lazily
// inside `send`, and providers are only ever built by `LuskoAIGate`, so a closed gate has created nothing.

import Foundation

protocol LuskoAIHTTPSending: Sendable {
    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse)
}

/// Refuses EVERY redirect. A 3xx from a consented host could otherwise carry the file text and the API key
/// (URLSession re-sends the body and, for same-scheme hops, the headers it was given) to a host nobody agreed to.
/// Passing nil makes the task finish with the 3xx response itself, which `LuskoAIHTTP.statusError` names.
final class LuskoAINoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class LuskoAIURLSessionTransport: LuskoAIHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var session: URLSession?
    private let protocolClasses: [AnyClass]?

    /// `protocolClasses` lets a test put a URLProtocol in front of the network.
    init(protocolClasses: [AnyClass]? = nil) { self.protocolClasses = protocolClasses }

    private func makeSession() -> URLSession {
        lock.lock(); defer { lock.unlock() }
        if let session { return session }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        let made = URLSession(configuration: configuration, delegate: LuskoAINoRedirectDelegate(), delegateQueue: nil)
        session = made
        return made
    }

    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = timeout
        let (data, response) = try await makeSession().data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LuskoAIError.badOutput("the server did not answer with HTTP") }
        return (data, http)
    }
}

enum LuskoAIHTTP {
    /// Joins a base URL and a path without doubling or dropping a slash.
    static func url(_ base: String, _ path: String) -> URL? {
        var b = base
        while b.hasSuffix("/") { b.removeLast() }
        let p = path.hasPrefix("/") ? path : "/" + path
        return URL(string: b + p)
    }

    /// The request URL, or a thrown error BEFORE anything is built or sent when the base address is not
    /// acceptable: https is required unless the host is this Mac, and a login in the address is refused.
    static func endpoint(_ base: String, _ path: String, allowTailnetHTTP: Bool = false) throws -> URL {
        if let problem = LuskoAIEndpoints.baseURLProblem(base, allowTailnetHTTP: allowTailnetHTTP) { throw LuskoAIError.policyBlocked(problem) }
        guard let url = url(base, path) else { throw LuskoAIError.notFound("The address \"\(base)\" is not valid.") }
        return url
    }

    /// Sends and maps every failure to a `LuskoAIError`. `secrets` are removed from anything that is returned.
    static func perform(_ transport: LuskoAIHTTPSending, _ request: URLRequest, timeout: TimeInterval, secrets: [String],
                        isLocal: Bool, providerName: String) async throws -> Data {
        do {
            let (data, response) = try await transport.send(request, timeout: timeout)
            guard (200..<300).contains(response.statusCode) else { throw statusError(response, data, secrets: secrets) }
            return data
        } catch let error as LuskoAIError {
            throw error
        } catch is CancellationError {
            throw LuskoAIError.cancelled
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw LuskoAIError.cancelled
            case .timedOut: throw LuskoAIError.timedOut(timeout)
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                throw LuskoAIError.notFound(isLocal
                    ? "\(providerName) is not running on this Mac, or the address is wrong."
                    : "Could not reach \(providerName): \(redact(error.localizedDescription, secrets)).")
            default: throw LuskoAIError.http(status: 0, body: redact(error.localizedDescription, secrets))
            }
        } catch {
            throw LuskoAIError.http(status: 0, body: redact(error.localizedDescription, secrets))
        }
    }

    static func statusError(_ response: HTTPURLResponse, _ data: Data, secrets: [String]) -> LuskoAIError {
        let body = redact(String(decoding: data.prefix(2_000), as: UTF8.self), secrets)
        if (300..<400).contains(response.statusCode) {
            let target = response.value(forHTTPHeaderField: "Location").flatMap { LuskoAIEndpoints.normalizedHost($0) }
            return .policyBlocked("The provider answered with a redirect\(target.map { " to \($0)" } ?? ""). Organizer never follows redirects, so nothing was sent there. Check the address in the provider settings.")
        }
        if response.statusCode == 429 {
            return .rateLimited(retryAfter: (response.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init))
        }
        return .http(status: response.statusCode, body: String(body.prefix(500)))
    }

    /// Removes every secret (and its URL-encoded form) from text that may be shown or logged.
    static func redact(_ text: String, _ secrets: [String]) -> String {
        var out = text
        for secret in secrets where secret.count >= 4 {
            out = out.replacingOccurrences(of: secret, with: "…")
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { out = out.replacingOccurrences(of: encoded, with: "…") }
        }
        return out
    }

    static func jsonBody(_ value: LuskoJSONValue) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func parse(_ data: Data) throws -> LuskoJSONValue {
        guard let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: data) else {
            throw LuskoAIError.badOutput("the provider's reply was not JSON: " + String(decoding: data.prefix(200), as: UTF8.self))
        }
        return value
    }
}
