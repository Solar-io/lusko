// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2: user-visible text for the AI layer. English only, ours. Pure.

import Foundation

enum LuskoAIStrings {
    static let consentTitle = "Send files to this provider?"
    static func consentBody(provider: String, destination: String) -> String {
        "To rename and sort files, Organizer sends the text it finds in them (and, if you allow it, small pictures) to \(provider) at \(destination). "
        + "Nothing is sent until you agree, and you are asked again if the address changes."
    }
    static let claudeConsentBody = "Organizer starts Claude Code on this Mac with your own login. File text is sent to Anthropic under your account. You are asked again if you choose a different Claude Code."
    static let keySaved = "Key saved"
    static let testing = "Testing…"

    /// The text a person sees for an error (docs PLAN-AI-ORGANIZER.md §2.6 table).
    static func message(for error: LuskoAIError) -> String {
        switch error {
        case .notEnabled: return "AI is off, so nothing was sent."
        case .missingKey(let provider): return "No API key is saved for \(provider). Add one in the provider settings."
        case .notFound(let what): return what
        case .notLoggedIn: return "Claude Code is not signed in, or its sign-in expired. Run `claude` once in Terminal, then type /login."
        case .unsupported(let what): return what
        case .http(let status, let body): return status == 0 ? body : "The provider answered \(status): \(body)"
        case .rateLimited(let after): return "The provider is rate limiting requests" + (after.map { ". Try again in \(Int($0)) seconds." } ?? ".")
        case .usageLimit(let text): return "Usage limit reached: \(text)"
        case .policyBlocked(let text): return text
        case .timedOut(let seconds): return "The provider did not answer within \(Int(seconds)) seconds."
        case .badOutput(let text): return "The provider's answer could not be used: \(text)"
        case .cancelled: return "Cancelled."
        }
    }

    static let claudeNotFound = "Claude Code was not found. Choose its location…"
    static let claudeBlocked = "This Mac would not let Lusko start Claude Code. Your administrator may block it."
    static func claudeTooOld(version: String, missing: String) -> String { "Claude Code \(version) is too old for Organizer (it has no \(missing)); update it." }
}
