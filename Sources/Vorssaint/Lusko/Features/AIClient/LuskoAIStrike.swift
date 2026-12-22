// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Strike's on-device model as an AI provider (kind `.strike`), for the Clipboard Organizer and Filer. PURE except for the engine it is handed, TEST-LINKED.
//
// Strike (the Writer feature) already downloads a local model and runs a bundled llama helper that listens only on a private unix socket. This
// provider asks THAT engine for a chat completion, so there is no second model in memory, no address, no key and no model name to configure, and
// nothing leaves the Mac. It does not name Writer: it speaks to `LuskoAIStrikeEngine`, which `Writer/Live/LuskoWriterStrikeBridge.swift` adopts, so
// the AI client and Writer stay decoupled and the tests drive a fake engine.
//
// Structured output: the batch's JSON schema goes out as `response_format: json_schema`, which llama-server turns into a grammar at the sampler, so
// the reply is well-formed JSON of that shape. `LuskoAIStructured` still validates it and repairs once, exactly as for every other provider.
// The context window is small (Strike's 4096 tokens), so the output cap is lower than other providers' and the Clipboard Organizer sends fewer,
// shorter items per request to this provider (`LuskoClipAIRunSettings`).

import Foundation

/// Whether Strike's model can answer right now, in the words a person can act on.
enum LuskoAIStrikeAvailability: Equatable, Sendable {
    case ready
    /// The model is not on this Mac yet (Strike downloads it from its own settings).
    case notDownloaded
    /// Strike is switched off or not installed, so its engine is not there.
    case off
    /// This build carries no language-model helper.
    case noHelper

    var isReady: Bool { self == .ready }

    /// Whether the on-device model can answer. Strike's typing switch is NOT an input: the model belongs to Lusko (Dictation, Clipboard and Filer use it),
    /// so it answers whenever Strike is installed, the helper is in this build and the chosen model is on disk, with typing on or off.
    static func resolve(installed: Bool, helperPresent: Bool, modelReady: Bool) -> LuskoAIStrikeAvailability {
        guard installed else { return .off }
        guard helperPresent else { return .noHelper }
        return modelReady ? .ready : .notDownloaded
    }

    var message: String {
        switch self {
        case .ready: return "Strike's model is ready."
        case .notDownloaded: return "Strike's model is not downloaded yet. Download it in Lusko settings, AI Models, then choose this again."
        case .off: return "Strike is off. Turn Strike on to use its model here."
        case .noHelper: return "This build of Lusko has no on-device language model."
        }
    }
}

enum LuskoAIStrikeResult: Equatable, Sendable {
    /// `choices[0].message.content`.
    case text(String)
    case unavailable(LuskoAIStrikeAvailability)
    /// The engine did not become ready, or its helper refused or dropped the call.
    case failed
    case timedOut
    case badResponse
    /// The reply stopped at the output limit: the text is only its beginning.
    case cutOff(String)
}

protocol LuskoAIStrikeEngine: Sendable {
    func availability() async -> LuskoAIStrikeAvailability
    /// Starts the engine if it is stopped (waiting for it), posts one `/v1/chat/completions` body and returns the reply's text. Never throws; `timeout` bounds the whole call.
    func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult
    /// Whether the model Strike has chosen reads pictures (it was loaded with a vision projector). Text-only unless an engine says otherwise.
    func acceptsImages() async -> Bool
    /// The same question, answered from Strike's saved choice of model with nothing started, for the places that plan a request (what to put in it, how big)
    /// and cannot wait on the engine. Read afresh on every call, never kept: the person can change Strike's model while Lusko runs. `acceptsImages()` still has
    /// the last word when the request is made.
    var chosenModelReadsPictures: Bool { get }
}

extension LuskoAIStrikeEngine {
    func acceptsImages() async -> Bool { false }
    var chosenModelReadsPictures: Bool { false }
}

struct LuskoAIStrikeProvider: LuskoAIProvider {
    let config: LuskoAIProviderConfig
    let engine: LuskoAIStrikeEngine?

    /// Strike's context is 4096 tokens shared by prompt and reply; a reply for a few clips is far below this.
    static let maxOutputTokens = 1_024
    /// Longest side of a picture sent to Strike's model, and its JPEG quality. The Qwen3.5 projector spends about one token per 32 by 32 pixels. Measured on this
    /// Mac with the Strike helper's own settings (4096 context): a square picture costs 82 tokens at 256 pixels, 274 at 512, 594 at 768 and 1,042 at 1,024, so 512
    /// leaves room for the prompt, the file's text and a 900-token reply.
    static let pictureSide = 512
    static let pictureQuality = 0.7

    /// A small model told to fill a free-text field or a list can loop on it until the window is spent, and the cut-off reply is not JSON. The schema goes out
    /// with a bound on every string and every list of strings that does not already have one; llama-server turns the bounds into the grammar, so the field
    /// must end. Lists of objects (the files, the items) are left alone: their length is the batch's.
    static let maxStringLength = 400
    static let maxListedStrings = 8

    var info: LuskoAIProviderInfo { config.providerInfo() }

    static func bounded(_ schema: LuskoJSONValue) -> LuskoJSONValue {
        switch schema {
        case .array(let values): return .array(values.map(bounded))
        case .object(var fields):
            for (key, value) in fields where key != "enum" && key != "const" { fields[key] = bounded(value) }
            if case .string("string")? = fields["type"], fields["maxLength"] == nil, fields["enum"] == nil, fields["const"] == nil {
                fields["maxLength"] = .int(maxStringLength)
            }
            if case .string("array")? = fields["type"], fields["maxItems"] == nil, case .object(let item)? = fields["items"], item["type"] == .string("string") {
                fields["maxItems"] = .int(maxListedStrings)
            }
            return .object(fields)
        default: return schema
        }
    }

    static func requestBody(_ request: LuskoAIRequest) -> Data {
        let messages = request.messages.map { message -> LuskoJSONValue in
            // Text-only messages keep the plain string they always had; a message with pictures uses OpenAI-style parts, which llama-server reads with its projector.
            guard !message.images.isEmpty else { return .object(["role": .string(message.role.rawValue), "content": .string(message.text)]) }
            var parts: [LuskoJSONValue] = [.object(["type": "text", "text": .string(message.text)])]
            for image in message.images {
                let url = "data:\(image.mediaType);base64,\(image.data.base64EncodedString())"
                parts.append(.object(["type": "image_url", "image_url": .object(["url": .string(url)])]))
            }
            return .object(["role": .string(message.role.rawValue), "content": .array(parts)])
        }
        var body: [String: LuskoJSONValue] = [
            "messages": .array(messages), "stream": .bool(false), "cache_prompt": .bool(true),
            "temperature": .double(request.temperature ?? 0), "max_tokens": .int(min(request.maxOutputTokens, maxOutputTokens)),
        ]
        if let schema = request.schema {
            body["response_format"] = .object(["type": "json_schema", "json_schema": .object(["name": "organizer_reply", "strict": true, "schema": bounded(schema)])])
        }
        return (try? LuskoAIHTTP.jsonBody(.object(body))) ?? Data()
    }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        guard let engine else { throw LuskoAIError.unsupported(LuskoAIStrikeAvailability.off.message) }
        if request.hasImages, !(await engine.acceptsImages()) {
            throw LuskoAIError.unsupported("Strike's model reads text only. Choose a model with vision in Lusko settings, AI Models.")
        }
        let started = Date()
        switch await engine.chat(body: Self.requestBody(request), timeout: request.timeout) {
        case .text(let text):
            return LuskoAIResponse(text: text, json: nil, modelUsed: config.models["text"] ?? "strike", usage: nil, elapsed: Date().timeIntervalSince(started))
        case .cutOff(let text):
            return LuskoAIResponse(text: text, json: nil, modelUsed: config.models["text"] ?? "strike", usage: nil,
                                   elapsed: Date().timeIntervalSince(started), cutOff: true)
        case .unavailable(let why): throw LuskoAIError.unsupported(why.message)
        case .failed: throw LuskoAIError.http(status: 0, body: "Strike's model did not start or stopped answering. Try again in a moment.")
        case .timedOut: throw LuskoAIError.timedOut(request.timeout)
        case .badResponse: throw LuskoAIError.badOutput("Strike's model sent a reply that could not be read")
        }
    }

    func test() async -> Result<String, LuskoAIError> {
        guard let engine else { return .failure(.unsupported(LuskoAIStrikeAvailability.off.message)) }
        let state = await engine.availability()
        return state.isReady ? .success(state.message) : .failure(.unsupported(state.message))
    }

    func listModels() async throws -> [String] { [config.models["text"] ?? "strike"] }
}
