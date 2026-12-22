// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). One adapter for everything that speaks the
// OpenAI chat-completions dialect: OpenAI, OpenRouter, Ollama, LM Studio, vLLM and hosted look-alikes.
// Test-linked. Built only by `LuskoAIGate`.
//
// Structured output field, checked against current docs 2026-10-24: `response_format` of type
// `json_schema` with `{name, strict, schema}` (OpenAI chat completions; Ollama's OpenAI-compatible
// endpoint accepts the same field). A server that ignores it still goes through `LuskoAIStructured`.

import Foundation

/// The `response_format` a request sends: a strict JSON Schema, a plain JSON object, or nothing (the prompt asks for JSON and the reply is checked).
enum LuskoAIJSONMode: Equatable, Sendable { case schema, object, none }

struct LuskoAIOpenAICompatibleProvider: LuskoAIProvider {
    let config: LuskoAIProviderConfig
    let transport: LuskoAIHTTPSending
    let keys: LuskoAIKeyStoring

    var info: LuskoAIProviderInfo { config.providerInfo() }

    private var base: String { config.baseURL ?? "" }

    private func key() throws -> String? {
        if let stored = try LuskoAIKeyBinding.sendableKey(for: config, keys: keys) { return stored }
        // A server on this Mac (Ollama, LM Studio) or on a private network (tailnet, LAN) usually needs no key; a hosted one always does.
        if config.keyIsOptional { return nil }
        throw LuskoAIError.missingKey(provider: config.title)
    }

    func requestBody(_ request: LuskoAIRequest, model: String, mode: LuskoAIJSONMode? = nil) -> LuskoJSONValue {
        var messages: [LuskoJSONValue] = []
        for message in request.messages {
            if message.images.isEmpty {
                messages.append(.object(["role": .string(message.role.rawValue), "content": .string(message.text)]))
            } else {
                var parts: [LuskoJSONValue] = [.object(["type": "text", "text": .string(message.text)])]
                for image in message.images {
                    let url = "data:\(image.mediaType);base64,\(image.data.base64EncodedString())"
                    parts.append(.object(["type": "image_url", "image_url": .object(["url": .string(url)])]))
                }
                messages.append(.object(["role": .string(message.role.rawValue), "content": .array(parts)]))
            }
        }
        var body: [String: LuskoJSONValue] = ["model": .string(model), "messages": .array(messages)]
        if let temperature = request.temperature { body["temperature"] = .double(temperature) }
        if let effort = request.reasoningEffort ?? config.reasoningEffort, !effort.isEmpty { body["reasoning_effort"] = .string(effort) }
        // OpenAI's newer models only accept max_completion_tokens; everything else still wants max_tokens.
        let usesNewField = URL(string: base)?.host?.lowercased() == "api.openai.com"
        body[usesNewField ? "max_completion_tokens" : "max_tokens"] = .int(request.maxOutputTokens)
        switch mode ?? jsonModes(for: request).first ?? .none {
        case .schema:
            if let schema = request.schema {
                body["response_format"] = .object(["type": "json_schema",
                                                   "json_schema": .object(["name": "organizer_reply", "strict": true, "schema": schema])])
            }
        case .object: body["response_format"] = .object(["type": "json_object"])
        case .none: break
        }
        return .object(body)
    }

    /// How a request with a schema asks for JSON, in the order it is tried. The strict `json_schema` comes first, except for a server on this Mac or
    /// the tailnet that the request marks `plainJSON`: that one gets `json_object` first. A long organize reply under a `json_schema` grammar made a
    /// local model (ornith-9b on Ollama, 2026-11-25) repeat itself to the output cap, while the same request as `json_object` finished in about a
    /// minute. Either way the reply is checked against the schema in Swift (`LuskoAIStructured`). A server that refuses a format gets the next,
    /// plainer one, down to prompt-only JSON.
    func jsonModes(for request: LuskoAIRequest) -> [LuskoAIJSONMode] {
        guard request.schema != nil else { return [.none] }
        return config.keyIsOptional && request.plainJSON ? [.object, .none] : [.schema, .object, .none]
    }

    /// Whether a refusal is about the response format (not about the key, the address or the model), so a plainer request may work.
    static func refusesStructuredFormat(_ error: LuskoAIError) -> Bool {
        guard case .http(let status, let body) = error else { return false }
        if status == 501 { return true }
        guard [400, 404, 405, 415, 422].contains(status) else { return false }
        let words = body.lowercased()
        return ["response_format", "json_schema", "json_object", "structured output", "unsupported"].contains { words.contains($0) }
    }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let capability: LuskoAICapability = request.hasImages ? .vision : .text
        guard let model = info.model(for: capability) ?? (capability == .vision ? nil : info.model(for: .text)) else {
            throw LuskoAIError.unsupported("\(config.title) has no \(capability.rawValue) model set. Choose one in the provider settings.")
        }
        let apiKey = try key()
        let url = try LuskoAIHTTP.endpoint(base, "chat/completions", allowTailnetHTTP: true)
        let started = Date()
        let modes = jsonModes(for: request)
        for (index, mode) in modes.enumerated() {
            do {
                return try await send(request, model: model, url: url, apiKey: apiKey, mode: mode, started: started)
            } catch let error as LuskoAIError where index + 1 < modes.count && Self.refusesStructuredFormat(error) {
                continue
            }
        }
        throw LuskoAIError.badOutput("no request was sent")
    }

    private func send(_ request: LuskoAIRequest, model: String, url: URL, apiKey: String?, mode: LuskoAIJSONMode, started: Date) async throws -> LuskoAIResponse {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey { urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        urlRequest.httpBody = try LuskoAIHTTP.jsonBody(requestBody(request, model: model, mode: mode))
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: request.timeout, secrets: [apiKey].compactMap { $0 },
                                                 isLocal: config.isLocal, providerName: config.title)
        let reply = try LuskoAIHTTP.parse(data)
        guard let choice = reply["choices"]?.arrayValue?.first, let content = choice["message"]?["content"]?.stringValue else {
            throw LuskoAIError.badOutput("the reply had no message text")
        }
        let usage = reply["usage"].map { LuskoAIUsage(inputTokens: $0["prompt_tokens"]?.intValue, outputTokens: $0["completion_tokens"]?.intValue) }
        if choice["finish_reason"]?.stringValue == "content_filter" { throw LuskoAIError.badOutput("the reply was stopped by a content filter") }
        // "length" is the server saying the reply hit the output limit (a thinking model's reasoning counts against it too).
        return LuskoAIResponse(text: content, json: nil, modelUsed: reply["model"]?.stringValue ?? model, usage: usage,
                               elapsed: Date().timeIntervalSince(started), cutOff: choice["finish_reason"]?.stringValue == "length")
    }

    func test() async -> Result<String, LuskoAIError> {
        var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: "Reply with the single word OK.")])
        request.maxOutputTokens = 16
        request.timeout = 30
        do {
            let response = try await complete(request)
            return .success("\(response.modelUsed) answered in \(LuskoAIFormat.seconds(response.elapsed, digits: 1)) s")
        } catch let error as LuskoAIError {
            return .failure(error)
        } catch {
            return .failure(.http(status: 0, body: error.localizedDescription))
        }
    }

    func listModels() async throws -> [String] {
        let apiKey = try key()
        let url = try LuskoAIHTTP.endpoint(base, "models", allowTailnetHTTP: true)
        var urlRequest = URLRequest(url: url)
        if let apiKey { urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: 30, secrets: [apiKey].compactMap { $0 },
                                                 isLocal: config.isLocal, providerName: config.title)
        return (try LuskoAIHTTP.parse(data)["data"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }.sorted()
    }
}
