// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's adjustable prompt and rules (2026-10-27: change them live while testing). PURE and TEST-LINKED.
//
// This exposes EXISTING behaviour and adds none: the L2 system prompt, the plain on/off checks of `LuskoWriterL2.reviewLoose`'s `kept`
// filter and length/overlap check, and the auto-versus-offer threshold. Every default is today's behaviour exactly. Each value is read from
// the defaults at the moment it is used (no cache), so a change on the Prompt and Rules page is live for the next sentence with no rebuild or restart.
// The safety rules (secure fields, field identity and stale-write checks, write verification and undo, Return never held, the
// exclusion lists) are NOT here and cannot be switched off. Nothing in this file logs or carries typed text.

import Foundation

enum LuskoWriterRules {
    /// The defaults the settings live in. Tests point this at a throwaway suite; the app uses the standard defaults like every other
    /// Writer setting.
    nonisolated(unsafe) static var store: UserDefaults = .standard

    /// The model-output checks that are plain on/off. `title` names the check on that page; `detail` is its one-line plain meaning.
    enum Rule: String, CaseIterable {
        case punctuationOnly, unsafeDeletion, unsafeInsertion, protectedSpans, digitRuns, lengthAndOverlap

        var key: String { "mixer.writer.rules." + rawValue }

        var title: String {
            switch self {
            case .punctuationOnly: return LuskoToolWords.text("Commas and apostrophes")
            case .unsafeDeletion: return LuskoToolWords.text("Deleted words")
            case .unsafeInsertion: return LuskoToolWords.text("Added words")
            case .protectedSpans: return LuskoToolWords.text("Links, code and quotes")
            case .digitRuns: return LuskoToolWords.text("Numbers")
            case .lengthAndOverlap: return LuskoToolWords.text("Rewritten sentences")
            }
        }

        var detail: String {
            switch self {
            case .punctuationOnly: return LuskoToolWords.text("Drops a fix that only moves a comma, semicolon or colon, or only removes an apostrophe.")
            case .unsafeDeletion: return LuskoToolWords.text("Drops a fix that deletes a word, unless the word was doubled or two words were joined.")
            case .unsafeInsertion: return LuskoToolWords.text("Drops a fix that adds words that are not a plain spelling or grammar fix.")
            case .protectedSpans: return LuskoToolWords.text("Drops a fix that changes a link, @mention, #tag, code, quoted text or file path.")
            case .digitRuns: return LuskoToolWords.text("Drops a fix that adds, removes or changes a number.")
            case .lengthAndOverlap: return LuskoToolWords.text("Ignores the whole answer when it is far longer or shorter than the sentence, or keeps too few of its words.")
            }
        }
    }

    /// The checks that are on, in the page's order.
    static var rulesOn: [Rule] { Rule.allCases.filter(isOn) }

    /// The page's first line: what Strike is using right now, in one sentence.
    static var summary: String {
        let on = rulesOn.count, all = Rule.allCases.count
        let checks = on == all ? String(format: LuskoToolWords.text("all %d checks"), all)
            : on == 0 ? LuskoToolWords.text("no checks") : String(format: LuskoToolWords.text("%d of %d checks"), on, all)
        let prompt = LuskoToolWords.text(promptDiffersFromDefault ? "your own prompt" : "the shipped prompt")
        let limit = autoSharePercent == defaultAutoSharePercent ? ""
            : String(format: LuskoToolWords.text(" Fixes up to %d %% of a sentence apply by themselves."), autoSharePercent)
        return String(format: LuskoToolWords.text("Strike is using %@ and %@."), prompt, checks) + limit
    }

    // MARK: toggles

    /// On unless the writer switched it off.
    static func isOn(_ rule: Rule) -> Bool {
        (store.object(forKey: rule.key) as? Bool) ?? true
    }

    static func setOn(_ rule: Rule, _ on: Bool) {
        if on { store.removeObject(forKey: rule.key) } else { store.set(false, forKey: rule.key) }
    }

    // MARK: threshold

    static let autoShareKey = "mixer.writer.rules.autoSharePercent"
    static let defaultAutoSharePercent = 25
    static let autoSharePercentRange = 0...100

    /// Up to this share of a sentence's words (and never fewer than `LuskoWriterL2.minimumAutoWords`) applies by itself; more is an offer.
    static var autoSharePercent: Int {
        guard let stored = store.object(forKey: autoShareKey) as? Int else { return defaultAutoSharePercent }
        return min(max(stored, autoSharePercentRange.lowerBound), autoSharePercentRange.upperBound)
    }

    static func setAutoSharePercent(_ percent: Int) {
        if percent == defaultAutoSharePercent { store.removeObject(forKey: autoShareKey) } else { store.set(percent, forKey: autoShareKey) }
    }

    static var autoShare: Double { Double(autoSharePercent) / 100 }

    // MARK: prompt

    static let promptKey = "mixer.writer.rules.systemPrompt"

    /// The stored override, or nil when there is none (empty or whitespace only counts as none).
    static var promptOverride: String? {
        guard let stored = store.string(forKey: promptKey), !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return stored
    }

    /// What the editable text area shows: the override, else the shipped guidance.
    static var editablePrompt: String { promptOverride ?? LuskoWriterL2.systemGuidance }

    /// What Strike adds after a writer's own prompt, so the override still tells the model how to read the frame. Shown read-only on that page.
    static let framingSentence = "The sentence to correct is inside <text></text> and <context> is only for reference. Reply with the corrected sentence inside <text></text>."

    /// What the model is told: the override plus the framing sentence when there is one, else the shipped guidance (which carries its own framing).
    static var systemPrompt: String { promptOverride.map { $0 + "\n" + framingSentence } ?? LuskoWriterL2.systemGuidance }

    /// Empty, whitespace only, or identical to the default clears the override.
    static func setPromptOverride(_ text: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == LuskoWriterL2.systemGuidance {
            store.removeObject(forKey: promptKey)
        } else {
            store.set(text, forKey: promptKey)
        }
    }

    static var promptDiffersFromDefault: Bool { promptOverride != nil }

    // MARK: reset

    static func resetPrompt() { store.removeObject(forKey: promptKey) }

    static func resetRules() {
        for rule in Rule.allCases { store.removeObject(forKey: rule.key) }
        store.removeObject(forKey: autoShareKey)
    }

    static func resetAll() { resetPrompt(); resetRules() }

    /// True when anything differs from the shipped behaviour.
    static var anyChanged: Bool {
        promptDiffersFromDefault || autoSharePercent != defaultAutoSharePercent || Rule.allCases.contains { !isOn($0) }
    }
}
