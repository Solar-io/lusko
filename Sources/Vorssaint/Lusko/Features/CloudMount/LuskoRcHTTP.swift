// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. The HTTP/1.1 half of the rc client, as pure functions: frame a
// request, parse a response, map it to a value or a `LuskoRcError`
// (docs/lusko/WPH-CLOUD-MOUNT.md §7.2: `LuskoUnixSocketTransport` is "HTTP/1.1 over
// AF_UNIX, basic auth"). URLSession cannot speak to a unix socket, so the Live
// transport writes these bytes to a POSIX socket and hands the reply back here.
//
// TEST-LINKED and PURE: no socket, no clock. The request always says
// `Connection: close`, so the Live reader reads to end of stream and this file
// decides where the body ends.

import Foundation

enum LuskoRcHTTP {
    struct Response: Equatable, Sendable {
        let status: Int
        let body: Data
    }

    enum ParseError: Error, Equatable, Sendable {
        /// No blank line ended the headers, or the status line is not HTTP.
        case malformed
        /// The body ended before its stated length or chunk.
        case truncated
    }

    /// One rc call as bytes. `path` is the method name (`core/version`).
    static func request(method: LuskoRcMethod, body: Data, user: String, password: String) -> Data {
        let credentials = Data((user + ":" + password).utf8).base64EncodedString()
        var head = "POST /" + method.rawValue + " HTTP/1.1\r\n"
        head += "Host: rc.sock\r\n"
        head += "Authorization: Basic " + credentials + "\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// Parses a complete reply (everything up to the end of stream).
    static func parse(_ raw: Data) throws -> Response {
        let separator = Data("\r\n\r\n".utf8)
        guard let split = raw.range(of: separator) else { throw ParseError.malformed }
        let headText = String(decoding: raw[raw.startIndex..<split.lowerBound], as: UTF8.self)
        let payload = Data(raw[split.upperBound...])
        var lines = headText.components(separatedBy: "\r\n")
        let statusLine = lines.removeFirst().split(separator: " ")
        guard statusLine.count >= 2, statusLine[0].hasPrefix("HTTP/"), let status = Int(statusLine[1]) else {
            throw ParseError.malformed
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            return Response(status: status, body: try dechunk(payload))
        }
        if let length = headers["content-length"].flatMap({ Int($0) }) {
            guard payload.count >= length else { throw ParseError.truncated }
            return Response(status: status, body: payload.prefix(length))
        }
        return Response(status: status, body: payload)
    }

    /// Decodes a chunked body. Trailers are ignored.
    static func dechunk(_ data: Data) throws -> Data {
        var out = Data()
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while true {
            guard let eol = data.range(of: crlf, in: index..<data.endIndex) else { throw ParseError.truncated }
            let sizeText = String(decoding: data[index..<eol.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw ParseError.malformed
            }
            index = eol.upperBound
            if size == 0 { return out }
            guard data.distance(from: index, to: data.endIndex) >= size + 2 else { throw ParseError.truncated }
            out.append(data[index..<data.index(index, offsetBy: size)])
            index = data.index(index, offsetBy: size + 2)
        }
    }

    /// A parsed reply as an rc value, or the mapped error. Status 200 with a JSON
    /// object is success; anything else goes through `LuskoRcError.classify`, which
    /// reads the body's `error` field alone.
    static func decode(_ response: Response) throws -> LuskoJSONValue {
        guard response.status == 200 else {
            throw LuskoRcError.classify(status: response.status, body: String(decoding: response.body, as: UTF8.self))
        }
        if response.body.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D }) { return .object([:]) }
        guard let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: response.body),
              case .object = value else {
            throw LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: nil)
        }
        return value
    }

    /// The error for a transport that never produced a reply (no socket, timeout, EOF).
    static let unreachable = LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: nil)
}
