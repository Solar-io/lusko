// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The two calls to the short-link service. Every failure is nil or false: the share itself never depends on it.
// TEST-LINKED.

import Foundation

struct LuskoShareLinkClient: Sendable {
    var timeout: TimeInterval = 5

    func create(server: URL, destination: String, expiresAt: Double?) -> LuskoShortLink? {
        var request = URLRequest(url: server)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["url": destination, "expiresAt": expiresAt.map { Int($0) as Any } ?? NSNull()]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (status, data) = send(request), status == 201, var link = Self.parse(data, server: server) else { return nil }
        link.expiresAt = expiresAt.map { $0.rounded(.down) }
        return link
    }

    /// A shortUrl that is not on the server that was asked is refused.
    static func parse(_ data: Data, server: URL) -> LuskoShortLink? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = object["code"] as? String, LuskoSharePath.isCode(code),
              let key = object["deleteKey"] as? String, !key.isEmpty, key.count <= 512,
              !key.unicodeScalars.contains(where: { $0.value < 33 || $0.value > 126 }),
              let text = object["shortUrl"] as? String, let url = URL(string: text),
              url.scheme == server.scheme, url.host == server.host, url.port == server.port,
              url.user == nil, url.query == nil, url.fragment == nil,
              url.path == server.path + "/" + code else { return nil }
        return LuskoShortLink(url: text, code: code, deleteKey: key, server: server.absoluteString)
    }

    /// True when the server says the link is gone.
    func delete(_ link: LuskoShortLink) -> Bool {
        guard LuskoSharePath.isCode(link.code), let server = URL(string: link.server),
              LuskoShareLinkService.isUsableServer(server) else { return false }
        var request = URLRequest(url: server.appendingPathComponent(link.code))
        request.httpMethod = "DELETE"
        request.setValue("Bearer " + link.deleteKey, forHTTPHeaderField: "Authorization")
        return send(request)?.0 == 204
    }

    private func send(_ request: URLRequest) -> (Int, Data)? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var result: (Int, Data)?
        let task = session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse { result = (http.statusCode, data ?? Data()) }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 1) == .timedOut { task.cancel(); return nil }
        return result
    }
}
