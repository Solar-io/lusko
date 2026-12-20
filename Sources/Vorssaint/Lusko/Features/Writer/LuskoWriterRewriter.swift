// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW1 (plan 6, sections 6.3 and 7). The service later wiring calls for one sentence: sentence + profile in, one of
//
//     .unchanged(why)                      the sentence already fits, or the model left it alone
//     .rewritten(text, summary, warnings)  every guard and both gate checks passed
//     .rejected(reason)                    nothing is applied; the sentence stays as typed
//
// out. It owns the order of work (profile -> pre-gate -> mask -> engine -> parse -> RG1-RG7 -> post-gate), the one-in-flight
// rule per sentence, cancellation, and the stale-result guard: if the sentence text or the caret differs from what the request
// saw by the time the model answers, the result is dropped. The caller supplies `live`, a closure that reads the field NOW.
//
// `rewrite` blocks (like every Writer engine call) and is meant to run on a background queue. PURE and TEST-LINKED: the engine
// is the LuskoWriterCompleting seam, so tests and the evaluation drive it with a fake. Nothing here logs.

import Foundation

struct LuskoWriterRewriteRequest {
    var sentence: String
    /// Identifies the sentence slot (for example its AX range). One request per key may be in flight.
    var key: String
    /// Caret offset when the request was made; a different caret when the answer arrives drops the result.
    var caret: Int?
    var profile: LuskoWriterProfile
    var dictionaryWords: Set<String> = []
    /// The previous sentence. Not sent to the model unless `LuskoWriterRewriterSettings.sendContext` is on.
    var context: String?
}

/// What the field holds right now.
struct LuskoWriterRewriteLiveState: Equatable {
    var sentence: String?
    var caret: Int?
}

enum LuskoWriterRewriteUnchanged: String, Equatable {
    /// The pre-gate found nothing to fix for this profile; the model was not called.
    case alreadyFits = "already-fits"
    /// The model returned the sentence as it was.
    case modelUnchanged = "model-unchanged"
}

enum LuskoWriterRewriteOutcome: Equatable {
    case unchanged(LuskoWriterRewriteUnchanged)
    case rewritten(text: String, summary: LuskoWriterRewriteGate.EditSummary, warnings: [String])
    case rejected(LuskoWriterRewriteReject)
}

struct LuskoWriterRewriterSettings: Equatable {
    var gate = LuskoWriterRewriteGateSettings()
    var guards = LuskoWriterRewriteGuardOptions()
    /// Off by default: RW0 showed the context line is copied into the rewrite. The guard layer still strips an echo when on.
    var sendContext = false
    /// The pre-gate. Off only for the evaluation's "model alone" measurement.
    var preGate = true
    /// The post-check on the edit. Off only for the evaluation's "model alone" measurement.
    var postGate = true
    var timeout: TimeInterval = 6
    /// A rewrite of more characters than this is the hotkey path's job (chunked), not a sentence rewrite.
    var maxSentenceCharacters = 600
}

final class LuskoWriterRewriter {
    private final class Flight { var cancelled = false }

    private let engine: LuskoWriterCompleting?
    private let settings: LuskoWriterRewriterSettings
    private let lock = NSLock()
    private var flights = [String: Flight]()

    init(engine: LuskoWriterCompleting?, settings: LuskoWriterRewriterSettings = LuskoWriterRewriterSettings()) {
        self.engine = engine
        self.settings = settings
    }

    /// Marks the in-flight request for `key` cancelled; its result is dropped when the model answers. False when none was running.
    @discardableResult
    func cancel(key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let flight = flights[key] else { return false }
        flight.cancelled = true
        return true
    }

    func cancelAll() {
        lock.lock(); defer { lock.unlock() }
        flights.values.forEach { $0.cancelled = true }
    }

    func isInFlight(key: String) -> Bool { lock.withLock { flights[key] != nil } }

    func rewrite(_ request: LuskoWriterRewriteRequest, live: () -> LuskoWriterRewriteLiveState) -> LuskoWriterRewriteOutcome {
        guard request.profile.enabled else { return .rejected(.profileDisabled) }
        let sentence = request.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LuskoWriterText.hasLetters(sentence), sentence.count <= settings.maxSentenceCharacters else { return .rejected(.notRewritable) }

        let flight = Flight()
        let admitted: Bool = lock.withLock {
            if flights[request.key] != nil { return false }
            flights[request.key] = flight
            return true
        }
        guard admitted else { return .rejected(.duplicateInFlight) }
        defer { lock.withLock { flights[request.key] = nil } }

        // Spelling only and Spelling and Grammar never reword: their fixes are the sentence review's, so no setting sends them here.
        if request.profile.basis == .spelling || request.profile.basis == .spellingGrammar { return .unchanged(.alreadyFits) }
        // PRE: a sentence that already fits is never sent to the model
        if settings.preGate, !LuskoWriterRewriteGate.needsRewrite(sentence, profile: request.profile, settings: settings.gate) {
            return .unchanged(.alreadyFits)
        }

        guard let masked = LuskoWriterMasking.mask(sentence, dictionaryWords: request.dictionaryWords) else { return .rejected(.unmaskable) }
        // nothing but protected spans: there is no wording to change
        let leftover = masked.text.replacingOccurrences(of: "\u{27E6}[0-9]+\u{27E7}", with: "", options: .regularExpression)
        guard LuskoWriterText.hasLetters(leftover) else { return .unchanged(.alreadyFits) }

        let context = settings.sendContext ? request.context : nil
        guard let completion = LuskoWriterRewritePrompt.request(masked: masked.text, profile: request.profile, context: context) else {
            return .rejected(.notRewritable)
        }
        guard let engine else { return .rejected(.engineUnavailable) }

        func dropped() -> LuskoWriterRewriteOutcome? {
            if lock.withLock({ flight.cancelled }) { return .rejected(.cancelled) }
            let now = live()
            if now.sentence?.trimmingCharacters(in: .whitespacesAndNewlines) != sentence || now.caret != request.caret { return .rejected(.stale) }
            return nil
        }
        if let outcome = dropped() { return outcome }

        let reply: String
        switch engine.complete(completion, timeout: settings.timeout) {
        case .failed(.unavailable): return .rejected(.engineUnavailable)
        case .failed(.timeout): return .rejected(.engineTimeout)
        case .failed(.badResponse): return .rejected(.engineBadResponse)
        case .text(let text): reply = text
        }
        if let outcome = dropped() { return outcome }

        let candidate: String
        switch LuskoWriterRewritePrompt.parse(reply) {
        case .failure(.empty): return .rejected(.replyEmpty)
        case .failure(.badFrame): return .rejected(.replyFrame)
        case .failure(.markup): return .rejected(.replyMarkup)
        case .success(let text): candidate = text
        }

        let verdict = LuskoWriterRewriteGuards.review(.init(original: sentence, masked: masked, candidate: candidate, profile: request.profile,
                                                          context: context, options: settings.guards))
        switch verdict {
        case .reject(let reason): return .rejected(reason)
        case .accept(let text, let warnings):
            if text.trimmingCharacters(in: .whitespacesAndNewlines) == sentence { return .unchanged(.modelUnchanged) }
            if settings.postGate {
                switch LuskoWriterRewriteGate.postCheck(original: sentence, rewritten: text, profile: request.profile, settings: settings.gate) {
                case .reject(let reason): return .rejected(reason)
                case .accept: break
                }
            }
            let summary = LuskoWriterRewriteGate.summarise(original: sentence, rewritten: text, profile: request.profile, settings: settings.gate)
            return .rewritten(text: text, summary: summary, warnings: warnings)
        }
    }
}
