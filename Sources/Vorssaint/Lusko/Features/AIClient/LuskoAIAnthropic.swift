// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). Anthropic Messages API, bring your own key.
// Test-linked. Built only by `LuskoAIGate`.
//
// Structured output field, checked against current docs 2026-10-24: `output_config.format` of type
// `json_schema` with the schema. (Header `anthropic-version: 2023-06-01`, key in `x-api-key`.) The reply is
// still put through `LuskoAIStructured`, so a model that ignores the schema is repaired once.

import Foundation

struct LuskoAIAnthropicProvider: LuskoAIProvider {
    let config: LuskoAIProviderConfig
    let transport: LuskoAIHTTPSending
    let keys: LuskoAIKeyStoring

    var info: LuskoAIProviderInfo { config.providerInfo() }

    private var base: String { (config.baseURL?.isEmpty == false ? config.baseURL : nil) ?? LuskoAIEndpoints.anthropic }

    private func key() throws -> String {
        guard let stored = try LuskoAIKeyBinding.sendableKey(for: config, keys: keys) else { throw LuskoAIError.missingKey(provider: config.title) }
        return stored
    }

    private func headers(_ request: inout URLRequest, key: String) {
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }

    func requestBody(_ request: LuskoAIRequest, model: String) -> LuskoJSONValue {
        let system = request.messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        var messages: [LuskoJSONValue] = []
        for message in request.messages where message.role != .system {
            var parts: [LuskoJSONValue] = []
            for image in message.images {
                parts.append(.object(["type": "image",
                                      "source": .object(["type": "base64", "media_type": .string(image.mediaType),
                                                         "data": .string(image.data.base64EncodedString())])]))
            }
            parts.append(.object(["type": "text", "text": .string(message.text)]))
            messages.append(.object(["role": .string(message.role.rawValue), "content": .array(parts)]))
        }
        var body: [String: LuskoJSONValue] = ["model": .string(model), "max_tokens": .int(request.maxOutputTokens), "messages": .array(messages)]
        if !system.isEmpty { body["system"] = .string(system) }
        if let temperature = request.temperature { body["temperature"] = .double(temperature) }
        if let schema = request.schema { body["output_config"] = .object(["format": .object(["type": "json_schema", "schema": schema])]) }
        return .object(body)
    }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let capability: LuskoAICapability = request.hasImages ? .vision : .text
        guard let model = info.model(for: capability) ?? (capability == .vision ? nil : info.model(for: .text)) else {
            throw LuskoAIError.unsupported("\(config.title) has no \(capability.rawValue) model set. Choose one in the provider settings.")
        }
        let apiKey = try key()
        let url = try LuskoAIHTTP.endpoint(base, "v1/messages")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        headers(&urlRequest, key: apiKey)
        urlRequest.httpBody = try LuskoAIHTTP.jsonBody(requestBody(request, model: model))

        let started = Date()
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: request.timeout, secrets: [apiKey], isLocal: false, providerName: config.title)
        let reply = try LuskoAIHTTP.parse(data)
        let text = (reply["content"]?.arrayValue ?? []).compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }.joined()
        let stop = reply["stop_reason"]?.stringValue
        let cutOff = stop == "max_tokens" || stop == "model_context_window_exceeded"
        // A refusal can leave half an answer behind.
        if stop == "refusal" { throw LuskoAIError.badOutput("the model refused") }
        // A thinking model can reach the limit before it writes any text.
        guard !text.isEmpty || cutOff else { throw LuskoAIError.badOutput("the reply had no text") }
        let usage = reply["usage"].map { LuskoAIUsage.anthropic($0) }
        return LuskoAIResponse(text: text, json: nil, modelUsed: reply["model"]?.stringValue ?? model, usage: usage, elapsed: Date().timeIntervalSince(started),
                               cutOff: cutOff)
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
        let url = try LuskoAIHTTP.endpoint(base, "v1/models?limit=100")
        var urlRequest = URLRequest(url: url)
        headers(&urlRequest, key: apiKey)
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: 30, secrets: [apiKey], isLocal: false, providerName: config.title)
        return (try LuskoAIHTTP.parse(data)["data"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }
    }
}
