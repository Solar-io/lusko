// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-7 delta (docs/lusko/WPW-WRITER.md WPW-7 as built; the Strike design notes sections 1, 2).
// PURE and TEST-LINKED: Foundation only. What Automatic mode decides beyond WPW-7's own planner, with the clock, the keys, the
// field and the engine all injected so every rule is a fixture:
//
//   * `LuskoWriterAutoTiming`   the debounce after a boundary (40-70 ms), "no fix while keys arrive faster than 35 ms apart", the
//                               lookup budget (skip a word when NSSpellChecker needs more than 20 ms) and the 400 ms of idle a
//                               model job waits for. The acceptance numbers: boundary key to corrected word p95 <= 120 ms,
//                               p50 <= 90 ms (replacing "teh -> the within 30 ms").
//   * `LuskoWriterBoundaryLatency` p50/p95 bookkeeping behind the signposts the live flow emits.
//   * `LuskoWriterAutoSkip`, `LuskoWriterAutoGate`  every reason Strike skips a fix and does not retry: Charm's own retype-skip
//                               reasons (spec 2.2) and the field-type skips (spec 1), each decided by one pure function.
//   * `LuskoWriterStaleGuard` (G11)  a model result is dropped when the text changed, or any key arrived, while it was computed.
//   * `LuskoWriterModelPolicy`  a sentence with fewer words than `minSentenceWords` is rules only (spec 2.4).
//   * `LuskoWriterAutoStats`    the A4 counter: model calls per word boundary (must stay under 25 %).

import Foundation

// MARK: - timing

enum LuskoWriterAutoTiming {
    /// Wait this long after the boundary key before acting, so a fast next key (typed ahead, a double space, an apostrophe) is
    /// seen first. Charm waits about 70 ms; the spec asks for 40-70.
    static let debounce: TimeInterval = 0.055
    static let debounceRange: ClosedRange<TimeInterval> = 0.040...0.070
    /// Do not write while real keys are still arriving closer together than this.
    static let minKeyGap: TimeInterval = 0.035
    /// Give up on a word that has waited this long (typing never settled long enough): the hold ran out.
    static let maxWait: TimeInterval = 0.300
    /// The spell-check lookup should take about this long; past `spellSkipAfter` the word is skipped (fail open).
    static let spellLookupBudget: TimeInterval = 0.005
    static let spellSkipAfter: TimeInterval = 0.020
    /// A model job (J1 pick, J3 body pass) starts only after this much idle following a boundary.
    static let modelIdle: TimeInterval = 0.400
    /// A model job is not waited for past this: the fix would be too far behind the typing to apply anyway.
    static let modelMaxWait: TimeInterval = 1.5
    /// Acceptance: boundary key down to corrected word on screen.
    static let p50Target: TimeInterval = 0.090
    static let p95Target: TimeInterval = 0.120

    enum Step: Equatable {
        case go
        case wait(TimeInterval)
        /// Typing never settled within `maxWait`: skip the word (reason `holdRanOut`).
        case abandon
    }

    /// What to do with the word whose boundary key came at `boundaryAt`, at time `now`, when the last real key came at
    /// `lastKeyAt` (equal to `boundaryAt` when nothing was typed after it).
    static func step(now: TimeInterval, boundaryAt: TimeInterval, lastKeyAt: TimeInterval) -> Step {
        let elapsed = now - boundaryAt
        if elapsed >= maxWait { return .abandon }
        if elapsed < debounce { return .wait(debounce - elapsed) }
        if lastKeyAt > boundaryAt {
            let gap = now - lastKeyAt
            if gap < minKeyGap { return .wait(minKeyGap - gap) }
        }
        return .go
    }

    /// A model job for a word whose boundary came at `boundaryAt`: go once `modelIdle` has passed since the last key.
    static func modelStep(now: TimeInterval, boundaryAt: TimeInterval, lastKeyAt: TimeInterval) -> Step {
        if now - boundaryAt >= modelMaxWait { return .abandon }
        let idle = now - max(lastKeyAt, boundaryAt)
        return idle >= modelIdle ? .go : .wait(modelIdle - idle)
    }
}

// MARK: - latency bookkeeping

struct LuskoWriterBoundaryLatency: Equatable {
    /// Kept small: the status file wants a recent window, not a history.
    static let capacity = 200
    /// The spec's evidence floor for a p50/p95 claim.
    static let minimumSamples = 30

    private(set) var samples: [Double] = []   // seconds

    mutating func record(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        samples.append(seconds)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }

    var count: Int { samples.count }
    var p50: Double { LuskoWriterEval.percentile(samples, 0.50) }
    var p95: Double { LuskoWriterEval.percentile(samples, 0.95) }

    /// True only with enough samples AND both targets met; with fewer samples there is no claim either way.
    var meetsTargets: Bool {
        count >= Self.minimumSamples && p50 <= LuskoWriterAutoTiming.p50Target && p95 <= LuskoWriterAutoTiming.p95Target
    }
}

/// STRIKE_LATENCY Track 0: where one review's time went, in seconds. `wait` is the trigger's debounce (the clock starts at the trigger),
/// `read` the AX read, `rules` the typo table and checker, `engine` the model call, `write` the AX range write and its read-back, and `hold`
/// the rest of the transaction (taking the keyboard, the undo record, measuring the red line, giving it back). Timings only, never text.
struct LuskoWriterReviewPhases: Equatable {
    var wait = 0.0
    var read = 0.0
    var rules = 0.0
    var engine = 0.0
    var write = 0.0
    var hold = 0.0
    /// Trigger to landed: the number `latencyP50Ms` is made of.
    var endToEnd = 0.0
    /// How long the person's keys waited: the whole write transaction (`write` + `hold`). Not a phase of the sum.
    var keyHold = 0.0

    var sum: Double { wait + read + rules + engine + write + hold }
    var milliseconds: [String: Double] {
        ["wait": wait * 1000, "read": read * 1000, "rules": rules * 1000, "engine": engine * 1000, "write": write * 1000, "hold": hold * 1000,
         "endToEnd": endToEnd * 1000, "keyHold": keyHold * 1000]
    }
}

/// The recent phases of landed reviews, for a median per phase in the status file.
struct LuskoWriterPhaseWindow: Equatable {
    static let capacity = 100
    private(set) var recent: [LuskoWriterReviewPhases] = []
    mutating func record(_ phases: LuskoWriterReviewPhases) {
        recent.append(phases)
        if recent.count > Self.capacity { recent.removeFirst(recent.count - Self.capacity) }
    }
    var count: Int { recent.count }
    /// Median milliseconds per phase (and `endToEnd`); empty with no samples.
    var p50Milliseconds: [String: Double] {
        guard !recent.isEmpty else { return [:] }
        var out = [String: Double]()
        for key in ["wait", "read", "rules", "engine", "write", "hold", "endToEnd", "keyHold"] {
            out[key] = LuskoWriterEval.percentile(recent.map { $0.milliseconds[key] ?? 0 }, 0.50)
        }
        return out
    }
}

// MARK: - skip reasons

enum LuskoWriterFieldKind: String, Equatable, CaseIterable {
    case normal, passwordField, secureInput, launcherApp, addressBar, formAutocomplete, singleLineWebField, terminal
}

enum LuskoWriterAutoSkip: String, Equatable, CaseIterable {
    // Charm's retype-skip reasons (spec 2.2). Each one is logged by code and never retried.
    /// The field did not read back as expected after an earlier fix.
    case fieldDidNotReadBack
    /// Another fix (or a held Return) still owns the keyboard.
    case anotherFixOwnsKeyboard
    /// The cursor did not step where it was expected to.
    case cursorDidNotStep
    /// The field's word does not end with the letters the keyboard saw.
    case fieldWordMismatch
    /// What was typed since the word is unknown (a click, a backspace into the word, a reset).
    case typingUnknown
    /// The hold ran out before there was a quiet moment to type in.
    case holdRanOut
    // Field-type skips (spec 1).
    case passwordField, secureInput, launcherApp, addressBar, formAutocomplete, singleLineWebField, terminal
    // Timing and policy.
    case spellCheckerSlow
    case tooManyNewer
    /// G11: a key arrived while a model job was running.
    case staleKey
    /// G11: the text changed while a model job was running.
    case staleText
    /// The word has several guesses and no clear winner, and the language engine is not ready (still loading, or not installed):
    /// the word is left alone, and says so. Words with one guess, a forced correction or a settled guess never come here.
    case modelNotReady
    /// STEP 2: the focused field is not the one the keys were typed into (a new document, a script, another field): the keys from before are
    /// dropped, the word is left alone and nothing is counted against the app.
    case fieldChanged
    /// STEP 3, host autocorrect (coexistence policy): the host already made the word Strike was about to make.
    case hostAlreadyFixed
    /// The host changed the word to something else on its own: Strike leaves it, and does not fight.
    case hostRewroteWord
    /// The field still trailed the keys when the patience ran out.
    case fieldLagging
    /// SENTENCE REVIEW: the sentence is not in the field as the review read it (typed in, deleted, sent): stale, nobody's fault.
    case reviewStale
    /// SENTENCE REVIEW: the fix would have landed later than 2 s after its trigger; dropped (text moving under the typist reads as a bug).
    case reviewTooLate
    /// SENTENCE REVIEW (L2 v2): the change is large; it was offered (or, with nothing to show an offer, left alone).
    case reviewOffered
    /// SENTENCE REVIEW: the sentence holds an object character (U+FFFC); its offsets cannot be trusted, so it is left alone.
    case objectInSentence
    /// SENTENCE REVIEW (Chromium key write): the focus moved while the keys were about to go; nothing was typed elsewhere, nobody's fault.
    case focusMoved
    /// SENTENCE REVIEW (key write): the caret was not at the end of the text, or something was selected; a key cannot put it back, so the sentence is left alone.
    case caretNotAtEnd
    /// SENTENCE REVIEW: the app exposes no text to read; Strike acts as Manual there.
    case axUnavailable
}

/// What the live flow knows when it is about to write a word fix. Unknown (`nil`) is "AX cannot say", which skips nothing.
struct LuskoWriterAutoFacts: Equatable {
    var field = LuskoWriterFieldKind.normal
    var previousFixReadBack = true
    var keyboardBusy = false
    var cursorSteppedAsExpected: Bool?
    var fieldWordMatchesKeys: Bool?
    var typingSinceKnown = true
    var holdExpired = false
}

enum LuskoWriterAutoGate {
    /// The field-type skips.
    static func fieldSkip(_ kind: LuskoWriterFieldKind) -> LuskoWriterAutoSkip? {
        switch kind {
        case .normal: return nil
        case .passwordField: return .passwordField
        case .secureInput: return .secureInput
        case .launcherApp: return .launcherApp
        case .addressBar: return .addressBar
        case .formAutocomplete: return .formAutocomplete
        case .singleLineWebField: return .singleLineWebField
        case .terminal: return .terminal
        }
    }

    /// The first reason not to write, in the order the person would be hurt: the kind of field, then who owns the keyboard,
    /// then whether the field can be trusted. Nil = go ahead.
    static func skipReason(_ f: LuskoWriterAutoFacts) -> LuskoWriterAutoSkip? {
        if let field = fieldSkip(f.field) { return field }
        if f.holdExpired { return .holdRanOut }
        if f.keyboardBusy { return .anotherFixOwnsKeyboard }
        if !f.previousFixReadBack { return .fieldDidNotReadBack }
        if !f.typingSinceKnown { return .typingUnknown }
        if f.fieldWordMatchesKeys == false { return .fieldWordMismatch }
        if f.cursorSteppedAsExpected == false { return .cursorDidNotStep }
        return nil
    }

    /// The field kind Strike can tell from the bundle id alone. A password manager is the locked app rule, a terminal the
    /// shipped Off rule; the rest of the kinds need facts about the field itself (see `LuskoWriterFieldKind`).
    static func fieldKind(bundleID: String, popupOpen: Bool, secureInput: Bool) -> LuskoWriterFieldKind {
        if secureInput { return .secureInput }
        if LuskoWriterAppRules.isLocked(bundleID) { return .passwordField }
        if LuskoWriterAppRules.isTerminal(bundleID) { return .terminal }
        if LuskoWriterAppRules.isLauncher(bundleID) { return .launcherApp }
        // A completion or autocomplete menu is open: Return or Tab belongs to it, and so does the word being completed.
        if popupOpen { return .formAutocomplete }
        return .normal
    }

    /// Maps a failed write's verification result to the skip reason Strike logs.
    static func reason(forMismatch reason: LuskoWriterAXVerification.Reason) -> LuskoWriterAutoSkip {
        switch reason {
        case .selectionNotCollapsed: return .cursorDidNotStep
        case .textDiffers: return .fieldWordMismatch
        }
    }

    /// Maps the Automatic verdict's refusals to skip reasons.
    static func reason(forVerdict skip: LuskoWriterAutomatic.Verdict.Skip) -> LuskoWriterAutoSkip {
        switch skip {
        case .bufferChanged: return .typingUnknown
        case .tooManyNewer: return .tooManyNewer
        }
    }
}

// MARK: - G11, staleness

struct LuskoWriterStaleSnapshot: Equatable {
    /// Real keys seen so far (never Strike's own posted ones).
    var keyCount: Int
    /// The text around the anchor: the shadow line.
    var line: String
}

enum LuskoWriterStaleGuard {
    /// G11: nil = the result is fresh. A key that arrived while the job ran drops the result even when the text happens to be
    /// the same again (a letter typed and deleted); a change with no key (a click, an app edit) drops it too.
    static func verdict(started: LuskoWriterStaleSnapshot, finished: LuskoWriterStaleSnapshot) -> LuskoWriterAutoSkip? {
        if finished.keyCount != started.keyCount { return .staleKey }
        if finished.line != started.line { return .staleText }
        return nil
    }
}

// MARK: - when the model may run

enum LuskoWriterModelPolicy {
    /// Spec 2.4: a sentence of fewer words than this is rules only. Charm's own threshold is not in its strings; four was the
    /// spec's suggestion and a guide, not a law. Measured 2026-10-26 (Qwen3-4B, 86 labelled lines, 0/40 correct lines changed either
    /// way): the free-form body pass on EVERY sentence fixes 78/86 against 69/86 with the four-word gate, and the pick alone adds
    /// two more words, so one word is the floor (a sentence with no word has nothing to fix). The guards are unchanged.
    static let minSentenceWords = 1

    static func allowsModel(sentenceWords: Int, minimum: Int) -> Bool {
        minimum <= 0 || sentenceWords >= minimum
    }

    /// Words in `text` that start at or after UTF-16 `offset` (the start of the sentence being worked on).
    static func wordCount(of text: String, from offset: Int = 0) -> Int {
        LuskoWriterText.words(in: text).filter { $0.range.lowerBound >= offset }.count
    }

    /// Words in the sentence being typed: everything after the last `.`, `?` or `!`.
    static func wordCountOfLastSentence(in text: String) -> Int {
        wordCount(of: text, from: lastSentenceStart(in: text))
    }

    /// How far back the text before the sentence still counts as context for the model (and is part of what it is shown).
    static let contextCharacters = 160

    /// Words in the sentence being typed plus the words in the `contextCharacters` before it. "I like beees" is three words
    /// alone but a pick with a clear subject when "What is your name." stands before it. The context is data the pick reads;
    /// it is never edited (the pick can only return a number that indexes the checker's guesses).
    static func wordCountWithContext(in text: String) -> Int {
        wordCount(of: text, from: max(0, lastSentenceStart(in: text) - contextCharacters))
    }

    private static func lastSentenceStart(in text: String) -> Int {
        let ns = text as NSString
        var index = ns.length - 1
        while index >= 0 {
            let u = ns.character(at: index)
            if u == 0x2E || u == 0x3F || u == 0x21 { return index + 1 }
            index -= 1
        }
        return 0
    }
}

// MARK: - the A4 counter

struct LuskoWriterAutoStats: Equatable {
    /// Word boundaries Automatic looked at (a lookup happened).
    private(set) var words = 0
    /// Fixes applied from a rule or a single guess, without the model.
    private(set) var appliedWithoutModel = 0
    /// Questions for the model (several guesses).
    private(set) var asks = 0
    /// Model jobs actually sent.
    private(set) var modelCalls = 0
    private(set) var staleDrops = 0
    private(set) var skips: [String: Int] = [:]

    mutating func recordWord() { words += 1 }
    mutating func recordAppliedWithoutModel() { appliedWithoutModel += 1 }
    mutating func recordAsk() { asks += 1 }
    mutating func recordModelCall() { modelCalls += 1 }
    /// SENTENCE REVIEW counters: reviews that read a sentence, reviews that changed it (written), reviews whose model answer was refused.
    private(set) var reviews = 0
    private(set) var reviewsLanded = 0
    private(set) var reviewsRefused = 0
    private(set) var reviewsRulesOnly = 0
    mutating func recordReview(modelCalled: Bool, rulesOnly: Bool, refused: Bool) {
        reviews += 1
        if modelCalled { modelCalls += 1 }
        if rulesOnly { reviewsRulesOnly += 1 }
        if refused { reviewsRefused += 1 }
    }
    mutating func recordReviewLanded() { reviewsLanded += 1 }
    /// Track 0: why a review went stale, split. `typing` is a key typed after the read (the person kept going); `text` is a field that no
    /// longer held the sentence at the place the review read it. Counts only.
    private(set) var reviewStaleTyping = 0
    private(set) var reviewStaleText = 0
    mutating func recordReviewStale(typing: Bool) { if typing { reviewStaleTyping += 1 } else { reviewStaleText += 1 } }
    /// Fixes written at a new place because an edit before the sentence moved it (carried over), and reviews answered from the sentence
    /// cache with no model call. Counts only.
    private(set) var reviewsCarried = 0
    private(set) var reviewCacheHits = 0
    mutating func recordReviewCarried() { reviewsCarried += 1 }
    mutating func recordReviewCacheHit() { reviewCacheHits += 1 }
    /// Track 0: reviews that landed and reviews that did not, per app. Bundle IDs and counts only, never text.
    /// `skips` splits `skipped` by reason for that app, so one app's skips can be told from another's.
    struct AppReviews: Codable, Equatable { var landed = 0; var skipped = 0; var skips: [String: Int] = [:] }
    private(set) var appReviews: [String: AppReviews] = [:]
    mutating func recordAppReview(_ bundleID: String, landed: Bool, reason: String? = nil) {
        if landed { appReviews[bundleID, default: AppReviews()].landed += 1; return }
        appReviews[bundleID, default: AppReviews()].skipped += 1
        if let reason { appReviews[bundleID, default: AppReviews()].skips[reason, default: 0] += 1 }
    }
    /// L2 v2: large changes shown as offers, and why a model answer was not used (guard codes, never text) with the last such code.
    private(set) var reviewsOffered = 0
    private(set) var reviewRefusals: [String: Int] = [:]
    private(set) var lastReviewNote: String?
    mutating func recordReviewOffered() { reviewsOffered += 1 }
    mutating func recordReviewRefusal(_ code: String) { reviewRefusals[code, default: 0] += 1; lastReviewNote = code }
    mutating func recordReviewNote(_ code: String) { lastReviewNote = code }
    mutating func recordSkip(_ reason: LuskoWriterAutoSkip) {
        skips[reason.rawValue, default: 0] += 1
        if reason == .staleKey || reason == .staleText { staleDrops += 1 }
    }

    /// RW3: sentence rewrites that landed by AX range (the L3 path). Counts only; never the text.
    private(set) var rewritesApplied = 0
    /// RW3: rewrites that did not land, by code (a rewrite guard, the pre-gate, a stale drop, a write that failed). Counts only.
    private(set) var rewriteSkips: [String: Int] = [:]
    /// RW3: the code of the most recent rewrite that did not land, for `writer status`.
    private(set) var lastRewriteSkip: String?

    mutating func recordRewriteApplied() { rewritesApplied += 1 }
    mutating func recordRewriteSkip(_ code: String) {
        rewriteSkips[code, default: 0] += 1
        lastRewriteSkip = code
    }

    /// Model calls per word boundary. A4: under 25 % over a 60 s soak.
    var modelCallRate: Double { words == 0 ? 0 : Double(modelCalls) / Double(words) }
    static let maxModelCallRate = 0.25
    var meetsModelBudget: Bool { modelCallRate < Self.maxModelCallRate }
}
