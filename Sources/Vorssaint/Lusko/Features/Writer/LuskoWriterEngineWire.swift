// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3.1). The bytes spoken to the helper over its private unix
// socket: a minimal HTTP/1.1 request writer and response reader, and the OpenAI-shaped chat body
// (the request/response shape of LuskoAIOpenAICompatible, copied rather than shared, so Writer never
// touches the AI client's providers, consent gate or activity log).
//
// PURE and TEST-LINKED. The socket itself is Live/LuskoWriterEngineProcess.swift.

import Foundation

enum LuskoWriterEngineWire {
    /// JSON for POST /v1/chat/completions. Temperature 0, one choice, no streaming, prompt cache on (§3.1).
    static func chatBody(_ request: LuskoWriterCompletionRequest) -> Data {
        var body: [String: Any] = [
            "messages": [["role": "system", "content": request.system], ["role": "user", "content": request.user]],
            "temperature": 0,
            "max_tokens": request.maxTokens,
            "stream": false,
            "cache_prompt": true,
        ]
        if let grammar = request.grammar { body["grammar"] = grammar }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    static func httpRequest(method: String, path: String, body: Data?, apiKey: String) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAuthorization: Bearer \(apiKey)\r\n"
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        return Data(head.utf8) + (body ?? Data())
    }

    struct Response: Equatable {
        var status: Int
        var body: Data
    }

    /// Parses a complete response, or returns nil while more bytes are needed. With `atEOF` a response without a
    /// Content-Length is taken to end at the end of the stream (Connection: close).
    static func parseResponse(_ data: Data, atEOF: Bool) -> Response? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headEnd = data.range(of: separator) else { return nil }
        let head = String(decoding: data[data.startIndex..<headEnd.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { return nil }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let status = Int(parts[1]) else { return nil }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[line.startIndex..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let rest = data[headEnd.upperBound...]
        if (headers["transfer-encoding"] ?? "").lowercased().contains("chunked") {
            guard let decoded = dechunk(Data(rest)) else { return nil }
            return Response(status: status, body: decoded)
        }
        if let length = headers["content-length"].flatMap({ Int($0) }) {
            guard rest.count >= length else { return nil }
            return Response(status: status, body: Data(rest.prefix(length)))
        }
        return atEOF ? Response(status: status, body: Data(rest)) : nil
    }

    /// Decodes a chunked body; nil until the terminating zero-length chunk has arrived.
    static func dechunk(_ data: Data) -> Data? {
        var out = Data()
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while true {
            guard let lineEnd = data.range(of: crlf, in: index..<data.endIndex) else { return nil }
            let sizeText = String(decoding: data[index..<lineEnd.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
            index = lineEnd.upperBound
            if size == 0 { return out }
            guard data.distance(from: index, to: data.endIndex) >= size + 2 else { return nil }
            out.append(data[index..<data.index(index, offsetBy: size)])
            index = data.index(index, offsetBy: size + 2)
        }
    }

    /// Whether a chat completion stopped at its `max_tokens` (`finish_reason` "length").
    static func cutOff(fromChat body: Data) -> Bool {
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return (object?["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String == "length"
    }

    /// `choices[0].message.content` of a chat completion, or nil when the body is not one.
    static func content(fromChat body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any], let content = message["content"] as? String else { return nil }
        return content
    }
}
