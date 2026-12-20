// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). The value types every AI provider shares.
// PURE, TEST-LINKED. Foundation only.

import Foundation

enum LuskoAICapability: String, Codable, Sendable, CaseIterable { case text, vision, embed }

/// An image already downscaled and stripped of metadata (`LuskoImageExtractor`), ready to send.
struct LuskoAIImage: Sendable, Equatable {
    var data: Data
    /// "image/jpeg" or "image/png".
    var mediaType: String
}

struct LuskoAIMessage: Sendable, Equatable {
    enum Role: String, Sendable { case system, user, assistant }
    var role: Role
    var text: String
    var images: [LuskoAIImage] = []

    init(role: Role, text: String, images: [LuskoAIImage] = []) { self.role = role; self.text = text; self.images = images }
}

struct LuskoAIRequest: Sendable {
    var messages: [LuskoAIMessage]
    /// JSON Schema for structured output; nil = free text.
    var schema: LuskoJSONValue?
    var maxOutputTokens = 4_000
    /// For a server on this Mac or the tailnet: send `json_object` instead of the strict `json_schema`. A long reply under a strict grammar can
    /// repeat itself to the output cap (ornith-9b, 2026-11-25); the reply is still checked against the schema. Hosted servers ignore it.
    var plainJSON = false
    var temperature: Double? = 0
    /// OpenAI-compatible servers only: sent as `reasoning_effort` ("none", "low", "medium", "high") when set, and it wins over the provider's own
    /// `reasoningEffort`. nil leaves the field out, so a server that rejects it is not asked.
    var reasoningEffort: String?
    var timeout: TimeInterval = 120
    // Metadata for the activity log. NEVER sent to the provider.
    var batchID: String?
    var fileCount = 1
    var fileNames: [String] = []
    /// Which pass and run this request belongs to, for the call recorder. NEVER sent to the provider.
    var trace = LuskoAITrace()
    /// Whether the provider may use its WEB tools (search and fetch) for this request. Only `claude -p` honours it, and then only those two
    /// tools are allowed: file tools and every other tool stay off. API providers get no tools key whatever this says.
    var webTools = false
    /// The context window (prompt and reply together, in tokens) the provider's model has, when the caller knows it. Used to tell a reply that ran out
    /// of window from one that hit its output limit. NEVER sent to the provider.
    var contextTokens: Int?

    init(messages: [LuskoAIMessage], schema: LuskoJSONValue? = nil) { self.messages = messages; self.schema = schema }

    var hasImages: Bool { messages.contains { !$0.images.isEmpty } }
    var imageCount: Int { messages.reduce(0) { $0 + $1.images.count } }

    /// What is actually sent: message text plus image bytes.
    var bytesSent: Int {
        messages.reduce(0) { total, message in
            total + message.text.utf8.count + message.images.reduce(0) { $0 + $1.data.count }
        }
    }
}

struct LuskoAIUsage: Sendable, Equatable {
    /// Every input token the request used: fresh, read from the provider's prompt cache and written to it.
    var inputTokens: Int?
    var outputTokens: Int?
    /// The part of `inputTokens` that came from or went into the prompt cache (cheaper or dearer than fresh input), when the provider says.
    var cachedInputTokens: Int? = nil

    /// Anthropic's `usage` object, which the Claude Code CLI repeats: `input_tokens` is only the FRESH input. Cache reads and cache writes
    /// are counted separately (`cache_read_input_tokens`, `cache_creation_input_tokens`) and must be added, or a request that was almost
    /// entirely cached reports ten input tokens against thousands of output tokens, and the rate and cost figures built on it are wrong.
    static func anthropic(_ usage: LuskoJSONValue) -> LuskoAIUsage {
        let fresh = usage["input_tokens"]?.intValue
        let read = usage["cache_read_input_tokens"]?.intValue
        let written = usage["cache_creation_input_tokens"]?.intValue
        let cached = (read == nil && written == nil) ? nil : (read ?? 0) + (written ?? 0)
        let total = (fresh == nil && cached == nil) ? nil : (fresh ?? 0) + (cached ?? 0)
        return LuskoAIUsage(inputTokens: total, outputTokens: usage["output_tokens"]?.intValue, cachedInputTokens: cached)
    }
}

/// Where a request came from, for the call recorder. Metadata only.
struct LuskoAITrace: Sendable, Equatable {
    /// `read`, `design`, `assign`, `tidy`, `fit` or `organize`. A repair retry is recorded as `repair`.
    var stage = ""
    var runID: Int64?
    var fileIDs: [String] = []
    var isRepair = false
}

/// One tool the model used while answering (a web search or fetch), as the provider reported it.
struct LuskoAIToolUse: Sendable, Equatable {
    var name: String
    var input: String
}

struct LuskoAIResponse: Sendable, Equatable {
    var text: String
    /// Set when the provider handed back structured data, or `LuskoAIStructured` parsed it from the text.
    var json: LuskoJSONValue?
    var modelUsed: String
    var usage: LuskoAIUsage?
    var elapsed: TimeInterval
    /// Web tools the model used while answering, when the provider reports them (`claude -p` with web tools on).
    var toolUses: [LuskoAIToolUse] = []
    /// The provider stopped because the reply reached its output limit (OpenAI's finish_reason "length"). Such a reply is cut off, not malformed:
    /// asking the model again with it only repeats the cost.
    var cutOff = false
}

enum LuskoAIError: Error, Equatable, Sendable {
    /// The gate is closed: nothing was sent.
    case notEnabled
    case missingKey(provider: String)
    /// The claude binary, or a local server, was not found / is not running.
    case notFound(String)
    case notLoggedIn(String)
    /// A capability or CLI flag is missing.
    case unsupported(String)
    case http(status: Int, body: String)
    case rateLimited(retryAfter: TimeInterval?)
    case usageLimit(String)
    /// Managed settings / MDM / Gatekeeper refused, or the user's own policy (consent, images) forbids it.
    case policyBlocked(String)
    case timedOut(TimeInterval)
    /// Not JSON, or a schema violation after one repair retry.
    case badOutput(String)
    case cancelled
}

enum LuskoAIFormat {
    /// "1.5": a decimal with a fixed point whatever the Mac's region, so a log line or a CSV reads the same everywhere.
    static func seconds(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

extension LuskoAIError {
    /// All the activity log ever records about a failure: the case name and, for HTTP, the status. Never a
    /// provider's body, a model's reply, a process's output or a file name, any of which can hold file content.
    var logLabel: String {
        switch self {
        case .notEnabled: return "notEnabled"
        case .missingKey: return "missingKey"
        case .notFound: return "notFound"
        case .notLoggedIn: return "notLoggedIn"
        case .unsupported: return "unsupported"
        case .http(let status, _): return "http(\(status))"
        case .rateLimited: return "rateLimited"
        case .usageLimit: return "usageLimit"
        case .policyBlocked: return "policyBlocked"
        case .timedOut: return "timedOut"
        case .badOutput: return "badOutput"
        case .cancelled: return "cancelled"
        }
    }
}

struct LuskoAIProviderInfo: Sendable, Equatable {
    var id: String
    var kind: LuskoAIProviderKind
    var displayName: String
    var isLocal: Bool
    var capabilities: Set<LuskoAICapability>
    /// capability -> model name
    var models: [LuskoAICapability: String]
    /// The context window of the provider's model, in tokens, when the configuration gives one.
    var contextTokens: Int?

    func model(for capability: LuskoAICapability) -> String? { models[capability] }
}
