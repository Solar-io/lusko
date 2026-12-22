// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2: user-visible text for the AI layer, ours. The errors and Claude Code lines read in the app's language.

import Foundation

enum LuskoAIStrings {
    static let consentTitle = "Send files to this provider?"
    static func consentBody(provider: String, destination: String) -> String {
        "To rename and sort files, Organizer sends the text it finds in them (and, if you allow it, small pictures) to \(provider) at \(destination). "
        + "Nothing is sent until you agree, and you are asked again if the address changes."
    }
    static let claudeConsentBody = "Organizer starts Claude Code on this Mac with your own login. File text is sent to Anthropic under your account. You are asked again if you choose a different Claude Code."
    static var keySaved: String { LuskoToolWords.text("Key saved") }
    static var testing: String { LuskoToolWords.text("Testing…") }

    /// The text a person sees for an error (docs PLAN-AI-ORGANIZER.md §2.6 table).
    static func message(for error: LuskoAIError) -> String {
        switch error {
        case .notEnabled: return LuskoToolWords.text("AI is off, so nothing was sent.")
        case .missingKey(let provider): return String(format: LuskoToolWords.text("No API key is saved for %@. Add one in the provider settings."), provider)
        case .notFound(let what): return LuskoToolWords.text(what)
        case .notLoggedIn: return LuskoToolWords.text("Claude Code is not signed in, or its sign-in expired. Run `claude` once in Terminal, then type /login.")
        case .unsupported(let what): return LuskoToolWords.text(what)
        case .http(let status, let body): return status == 0 ? LuskoToolWords.text(body) : String(format: LuskoToolWords.text("The provider answered %@: %@"), "\(status)", body)
        case .rateLimited(let after): return after.map { String(format: LuskoToolWords.text("The provider is rate limiting requests. Try again in %@ seconds."), "\(Int($0))") } ?? LuskoToolWords.text("The provider is rate limiting requests.")
        case .usageLimit(let text): return String(format: LuskoToolWords.text("Usage limit reached: %@"), text)
        case .policyBlocked(let text): return LuskoToolWords.text(text)
        case .timedOut(let seconds): return String(format: LuskoToolWords.text("The provider did not answer within %@ seconds."), "\(Int(seconds))")
        case .badOutput(let text): return String(format: LuskoToolWords.text("The provider's answer could not be used: %@"), LuskoToolWords.text(text))
        case .cancelled: return LuskoToolWords.text("Cancelled.")
        }
    }

    static var claudeNotFound: String { LuskoToolWords.text("Claude Code was not found. Choose its location…") }
    static var claudeBlocked: String { LuskoToolWords.text("This Mac would not let Lusko start Claude Code. Your administrator may block it.") }
    static func claudeTooOld(version: String, missing: String) -> String { String(format: LuskoToolWords.text("Claude Code %@ is too old for Organizer (it has no %@); update it."), version, missing) }
}
