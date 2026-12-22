// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// "Try a sentence" on the Strike window's Prompt and Rules page (2026-10-27: tweak the prompt and rules live). PURE and TEST-LINKED.
//
// One sentence goes to the model with the prompt as it is at that moment, through the same request, frame and review the live path uses
// (`LuskoWriterL2.request`, `parseSubstitute`, `reviewLoose`). The answer is kept, and `outcome` applies the checks to it again whenever
// one is switched, so a check shows its effect at once without asking the model again. A prompt edit makes the answer stale (`isStale`):
// only a new answer can show a new prompt. The typo list that runs before the model while typing is not part of a trial.
// Nothing here writes into a field or logs text; the sentence and the answer live in the page's memory only.

import Foundation

enum LuskoWriterRulesTrial {
    /// The model's answer to one sentence, and the prompt it was asked with.
    struct Answer: Equatable {
        var sentence: String
        /// The sentence without its leading space and final mark: what the model sees.
        var body: String
        /// Where `body` starts in `sentence`, in UTF-16 units.
        var offset: Int
        /// The model's corrected `body`, frame removed.
        var reply: String
        /// The system prompt the request carried.
        var prompt: String
    }

    enum Failure: Error, Equatable {
        /// No letters: nothing is sent.
        case nothingToTry
        /// The engine did not answer in time, or is not running.
        case noAnswer
        /// The answer was not a sentence inside <text></text>.
        case unreadable
    }

    enum Verdict: Equatable {
        /// Strike would write the fix by itself.
        case applies
        /// The fix is bigger than the size limit, so Strike would offer it instead.
        case offered
        /// The model changed nothing, or the checks took out every change.
        case unchanged
        /// A check refused the whole answer.
        case ignored
    }

    /// One change of the model's that a check took out.
    struct Note: Equatable {
        var rule: LuskoWriterRules.Rule
        var old: String
        var new: String

        /// "3 → 2", "adds code", "deletes Your", with the spaces at the edges trimmed.
        var change: String {
            let before = old.trimmingCharacters(in: .whitespaces), after = new.trimmingCharacters(in: .whitespaces)
            if before.isEmpty { return String(format: LuskoToolWords.text("adds \u{201C}%@\u{201D}"), after) }
            if after.isEmpty { return String(format: LuskoToolWords.text("deletes \u{201C}%@\u{201D}"), before) }
            return "\u{201C}\(before)\u{201D} \u{2192} \u{201C}\(after)\u{201D}"
        }
    }

    struct Outcome: Equatable {
        var verdict: Verdict
        /// The model's whole sentence: the answer with the sentence's own leading space and final mark around it.
        var model: String
        /// What Strike would write.
        var strike: String
        var dropped: [Note]
        /// The check that refused the whole answer, when it is one the page lists.
        var ignoredBy: LuskoWriterRules.Rule?
        /// Why the whole answer was refused, in plain words.
        var ignoredReason: String?
    }

    /// Asks the model once. Blocks for up to `timeout`; call it off the main thread.
    static func ask(_ sentence: String, engine: LuskoWriterCompleting, timeout: TimeInterval) -> Result<Answer, Failure> {
        guard let window = LuskoWriterPipeline.bodyWindow(of: sentence),
              let request = LuskoWriterL2.request(body: window.text, preceding: "") else { return .failure(.nothingToTry) }
        guard case .text(let raw) = engine.complete(request, timeout: timeout) else { return .failure(.noAnswer) }
        guard let parsed = LuskoWriterPrompt.parseSubstitute(raw) else { return .failure(.unreadable) }
        let reply = window.text.contains("<") || window.text.contains(">") ? LuskoWriterL2.unescapeAngles(parsed) : parsed
        return .success(Answer(sentence: sentence, body: window.text, offset: window.offset, reply: reply, prompt: request.system))
    }

    /// The checks as they are now, applied to `answer`. Cheap and pure: the page calls it again on every switch.
    static func outcome(_ answer: Answer) -> Outcome {
        let ns = answer.sentence as NSString
        let end = min(answer.offset + answer.body.utf16.count, ns.length)
        let head = ns.substring(to: min(answer.offset, ns.length)), tail = ns.substring(from: end)
        let mark = LuskoWriterText.trailingMark(of: answer.sentence).mark
        let review = LuskoWriterL2.reviewLoose(body: answer.body, candidate: answer.reply, precedingText: "", mark: mark)
        let notes = review.dropped.map { Note(rule: $0.rule, old: $0.edit.old, new: $0.edit.new) }
        let model = head + answer.reply + tail
        if let refused = review.refusedBy {
            let rule: LuskoWriterRules.Rule? = refused == .l2Overlap ? .lengthAndOverlap : refused == .l2Protected ? .protectedSpans : nil
            return Outcome(verdict: .ignored, model: model, strike: answer.sentence, dropped: [], ignoredBy: rule,
                           ignoredReason: reason(refused))
        }
        let strike = head + review.text + tail
        let verdict: Verdict = review.text == answer.body ? .unchanged : review.routing == .offer ? .offered : .applies
        return Outcome(verdict: verdict, model: model, strike: strike, dropped: notes, ignoredBy: nil, ignoredReason: nil)
    }

    /// True when the prompt changed after `answer` was asked for.
    static func isStale(_ answer: Answer) -> Bool { answer.prompt != LuskoWriterRules.systemPrompt }

    static func reason(_ id: LuskoWriterGuardID) -> String {
        switch id {
        case .l2Overlap: return LuskoToolWords.text("The answer was far longer or shorter than the sentence, or kept too few of its words.")
        case .l2Protected: return LuskoToolWords.text("The answer changed a link, code or quoted text in a way Strike could not separate from the rest.")
        case .l2Echo: return LuskoToolWords.text("The answer repeated the text before the sentence. This safety check is always on.")
        case .g7: return LuskoToolWords.text("The answer read like a reply, not a corrected sentence. This safety check is always on.")
        case .alignment: return LuskoToolWords.text("Strike could not line the answer up with the sentence. This safety check is always on.")
        default: return LuskoToolWords.text("A developer check refused the answer.")
        }
    }
}
