// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). Google Gemini generateContent, bring your own key.
// Test-linked. Built only by `LuskoAIGate`.
//
// Structured output, checked against current docs 2026-10-24: `generationConfig.responseMimeType =
// "application/json"` plus a schema. The documented REST example uses `responseSchema` (an OpenAPI subset
// with upper-case types); Google also documents `responseJsonSchema`, which takes plain JSON Schema, and that is
// what is sent here so the one schema works for every provider. NOT exercised against the live service
// (no key was spent): if a model rejects it the 400 body is shown and the reply path falls back to the
// repair retry. The key goes in the `x-goog-api-key` header, never in the URL.

import Foundation

struct LuskoAIGeminiProvider: LuskoAIProvider {
    let config: LuskoAIProviderConfig
    let transport: LuskoAIHTTPSending
    let keys: LuskoAIKeyStoring

    var info: LuskoAIProviderInfo { config.providerInfo() }

    private var base: String { (config.baseURL?.isEmpty == false ? config.baseURL : nil) ?? LuskoAIEndpoints.gemini }

    private func key() throws -> String {
        guard let stored = try LuskoAIKeyBinding.sendableKey(for: config, keys: keys) else { throw LuskoAIError.missingKey(provider: config.title) }
        return stored
    }

    func requestBody(_ request: LuskoAIRequest) -> LuskoJSONValue {
        var body: [String: LuskoJSONValue] = [:]
        let system = request.messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        if !system.isEmpty { body["systemInstruction"] = .object(["parts": .array([.object(["text": .string(system)])])]) }
        var contents: [LuskoJSONValue] = []
        for message in request.messages where message.role != .system {
            var parts: [LuskoJSONValue] = [.object(["text": .string(message.text)])]
            for image in message.images {
                parts.append(.object(["inline_data": .object(["mime_type": .string(image.mediaType), "data": .string(image.data.base64EncodedString())])]))
            }
            contents.append(.object(["role": .string(message.role == .assistant ? "model" : "user"), "parts": .array(parts)]))
        }
        body["contents"] = .array(contents)
        var generation: [String: LuskoJSONValue] = ["maxOutputTokens": .int(request.maxOutputTokens)]
        if let temperature = request.temperature { generation["temperature"] = .double(temperature) }
        if let schema = request.schema {
            generation["responseMimeType"] = "application/json"
            generation["responseJsonSchema"] = schema
        }
        body["generationConfig"] = .object(generation)
        return .object(body)
    }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let capability: LuskoAICapability = request.hasImages ? .vision : .text
        guard let model = info.model(for: capability) ?? (capability == .vision ? nil : info.model(for: .text)) else {
            throw LuskoAIError.unsupported("\(config.title) has no \(capability.rawValue) model set. Choose one in the provider settings.")
        }
        let apiKey = try key()
        let url = try LuskoAIHTTP.endpoint(base, "v1beta/models/\(model):generateContent")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try LuskoAIHTTP.jsonBody(requestBody(request))

        let started = Date()
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: request.timeout, secrets: [apiKey], isLocal: false, providerName: config.title)
        let reply = try LuskoAIHTTP.parse(data)
        let parts = reply["candidates"]?.arrayValue?.first?["content"]?["parts"]?.arrayValue ?? []
        let text = parts.compactMap { $0["text"]?.stringValue }.joined()
        let finish = reply["candidates"]?.arrayValue?.first?["finishReason"]?.stringValue
        let cutOff = finish == "MAX_TOKENS"
        // Any other early stop (SAFETY, RECITATION and so on) leaves half an answer behind.
        if !text.isEmpty, !cutOff, let finish, finish != "STOP" { throw LuskoAIError.badOutput("the reply stopped early (\(finish))") }
        guard !text.isEmpty || cutOff else {
            let why = reply["promptFeedback"]?["blockReason"]?.stringValue ?? reply["candidates"]?.arrayValue?.first?["finishReason"]?.stringValue
            throw LuskoAIError.badOutput("the reply had no text" + (why.map { " (\($0))" } ?? ""))
        }
        let usage = reply["usageMetadata"].map { LuskoAIUsage(inputTokens: $0["promptTokenCount"]?.intValue, outputTokens: $0["candidatesTokenCount"]?.intValue) }
        return LuskoAIResponse(text: text, json: nil, modelUsed: reply["modelVersion"]?.stringValue ?? model, usage: usage, elapsed: Date().timeIntervalSince(started),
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
        let url = try LuskoAIHTTP.endpoint(base, "v1beta/models?pageSize=200")
        var urlRequest = URLRequest(url: url)
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let data = try await LuskoAIHTTP.perform(transport, urlRequest, timeout: 30, secrets: [apiKey], isLocal: false, providerName: config.title)
        return (try LuskoAIHTTP.parse(data)["models"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
            .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
    }
}
