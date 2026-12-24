// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). Structured output that does not depend on any
// one provider honouring a schema: build the schema, pull JSON out of whatever came back, check it against
// the schema, and make ONE repair retry before giving up. PURE except `complete`. Test-linked.

import Foundation

enum LuskoAISchema {
    static func object(_ properties: [String: LuskoJSONValue], required: [String]? = nil) -> LuskoJSONValue {
        .object(["type": "object", "properties": .object(properties),
                 "required": .array((required ?? properties.keys.sorted()).map { .string($0) }), "additionalProperties": false])
    }
    static func string(enum values: [String]? = nil) -> LuskoJSONValue {
        var o: [String: LuskoJSONValue] = ["type": "string"]
        if let values { o["enum"] = .array(values.map { .string($0) }) }
        return .object(o)
    }
    static var number: LuskoJSONValue { .object(["type": "number"]) }
    static var integer: LuskoJSONValue { .object(["type": "integer"]) }
    static var boolean: LuskoJSONValue { .object(["type": "boolean"]) }
    static func array(of items: LuskoJSONValue) -> LuskoJSONValue { .object(["type": "array", "items": items]) }
}

enum LuskoAIStructured {
    /// The first JSON value in `text`: the whole text, a fenced block, or the first balanced object or array
    /// inside prose. String-aware, so a brace inside a quoted value does not end the search early.
    static func extractJSON(_ text: String) -> LuskoJSONValue? {
        func decode(_ s: Substring) -> LuskoJSONValue? {
            guard let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(s.utf8)) else { return nil }
            switch value { case .object, .array: return value; default: return nil }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let whole = decode(Substring(trimmed)) { return whole }
        let chars = Array(trimmed)
        var index = 0
        while index < chars.count {
            let c = chars[index]
            if c == "{" || c == "[" {
                if let end = balancedEnd(chars, from: index), let value = decode(Substring(String(chars[index...end]))) { return value }
            }
            index += 1
        }
        return nil
    }

    private static func balancedEnd(_ chars: [Character], from start: Int) -> Int? {
        var depth = 0, inString = false, escaped = false
        for i in start..<chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true
            case "{", "[": depth += 1
            case "}", "]":
                depth -= 1
                if depth == 0 { return i }
            default: break
            }
        }
        return nil
    }

    /// The first way `value` breaks `schema`, or nil. Covers the keywords Organizer's schemas use: type,
    /// enum, required, properties, additionalProperties:false, items.
    static func violation(of value: LuskoJSONValue, schema: LuskoJSONValue, path: String = "$") -> String? {
        guard let rules = schema.objectValue else { return nil }
        if let type = rules["type"]?.stringValue {
            let ok: Bool
            switch (type, value) {
            case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("null", .null): ok = true
            case ("number", .int), ("number", .double): ok = true
            case ("integer", .int): ok = true
            case ("integer", .double(let d)): ok = d == d.rounded()
            default: ok = false
            }
            if !ok { return "\(path) must be \(type)" }
        }
        if let allowed = rules["enum"]?.arrayValue, !allowed.contains(value) {
            return "\(path) must be one of " + allowed.compactMap(\.stringValue).joined(separator: ", ")
        }
        if case .object(let fields) = value {
            for name in (rules["required"]?.arrayValue ?? []).compactMap(\.stringValue) where fields[name] == nil {
                return "\(path) is missing \"\(name)\""
            }
            let properties = rules["properties"]?.objectValue ?? [:]
            if rules["additionalProperties"]?.boolValue == false, let extra = fields.keys.sorted().first(where: { properties[$0] == nil }) {
                return "\(path) has an unexpected \"\(extra)\""
            }
            for (name, sub) in properties.sorted(by: { $0.key < $1.key }) {
                if let child = fields[name], let problem = violation(of: child, schema: sub, path: "\(path).\(name)") { return problem }
            }
        }
        if case .array(let items) = value, let itemSchema = rules["items"] {
            for (i, item) in items.enumerated() {
                if let problem = violation(of: item, schema: itemSchema, path: "\(path)[\(i)]") { return problem }
            }
        }
        return nil
    }

    static func repairPrompt(_ problem: String) -> String {
        "Your previous reply was not valid JSON for this schema: \(problem). Reply with only the corrected JSON."
    }

    /// Completes a request that carries a schema. The answer is accepted only if it parses and satisfies the
    /// schema; otherwise ONE repair request is made (the bad reply plus the problem), and a second failure is
    /// `badOutput`. A request without a schema passes straight through.
    static func complete(_ provider: LuskoAIProvider, _ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        guard let schema = request.schema else { return try await provider.complete(request) }
        var response = try await provider.complete(request)
        // A thinking model whose reasoning ran to the output limit leaves nothing to read. Ask once more with reasoning off, where the server takes
        // `reasoning_effort`, before giving up on the request.
        if response.cutOff, provider.info.kind == .openAICompatible, request.reasoningEffort != "none", !filledWindow(response, request),
           (response.json ?? extractJSON(response.text)) == nil {
            var again = request
            again.reasoningEffort = "none"
            response = try await provider.complete(again)
        }
        // A reply cut off at the output limit is not malformed: it stops mid-answer, so a repair would send the same text back and pay for it again.
        try rejectCutOff(response, request)
        if let problem = check(response, schema) {
            var retry = request
            retry.trace.isRepair = true
            retry.messages.append(LuskoAIMessage(role: .assistant, text: response.text))
            retry.messages.append(LuskoAIMessage(role: .user, text: repairPrompt(problem)))
            retry.messages = retry.messages.map { m in var copy = m; if m.role == .assistant { copy.images = [] }; return copy }
            response = try await provider.complete(retry)
            try rejectCutOff(response, request)
            if let again = check(response, schema) { throw LuskoAIError.badOutput(again) }
        }
        response.json = response.json ?? extractJSON(response.text)
        return response
    }

    /// A cut-off reply is named for what ran out. When the request and the reply together reached the model's window (the request's `contextTokens`), the
    /// window was the limit, whatever the reply limit was. Otherwise the reply limit was.
    private static func filledWindow(_ response: LuskoAIResponse, _ request: LuskoAIRequest) -> Bool {
        guard let window = request.contextTokens, let input = response.usage?.inputTokens, let output = response.usage?.outputTokens else { return false }
        return input + output >= window - window / 100
    }

    /// In both cut-off messages below, so a tool with its own words for a cut-off reply can tell one from a malformed reply.
    private static let cutOffPhrase = "the reply was cut off"

    static func saysCutOff(_ why: String) -> Bool { why.contains(cutOffPhrase) }

    private static func rejectCutOff(_ response: LuskoAIResponse, _ request: LuskoAIRequest) throws {
        guard response.cutOff else { return }
        if filledWindow(response, request), let window = request.contextTokens {
            throw LuskoAIError.badOutput("the request and the reply together filled the model's context window of \(window) tokens, so \(cutOffPhrase) before it finished. The window is the provider's contextTokens setting")
        }
        throw LuskoAIError.badOutput("\(cutOffPhrase) at its output limit of \(request.maxOutputTokens) tokens before it finished. Raise the reply limit in the settings, or use a model that stops on its own")
    }

    /// nil when the response is acceptable.
    private static func check(_ response: LuskoAIResponse, _ schema: LuskoJSONValue) -> String? {
        guard let json = response.json ?? extractJSON(response.text) else { return "the reply contained no JSON object" }
        return violation(of: json, schema: schema)
    }
}
