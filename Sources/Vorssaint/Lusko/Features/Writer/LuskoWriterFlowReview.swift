// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure, SENTENCE REVIEW (STRIKE_INPUT_LAYER_REVIEW.md Addendum 3). TEST-LINKED. The flow half: when to review, and
// the one write transaction a review ends in. The pure half (which sentence, which span, the model's answer under the L2 guards) is
// `LuskoWriterSentenceReview`.
//
//   triggers     `.?!` + space (150 ms debounce) | Return (120 ms later, so an app that sends has cleared its field) | a pause of the panel's Pause length (Automatic only; Sentence-end never reviews on a pause)
//                (700-1200) with three or more words since the last review
//   never        hold a Return, write while a word is being typed, review a field Strike cannot read (Manual there)
//   transaction  hold real keys -> find the sentence in the field AGAIN (stale = skip, nobody's fault) -> wait for keys in flight ->
//                AX range write -> caret back -> read back -> shadow follows -> release the keys
//   undo         one record per review; Cmd-Z only when no key came since; the panel's Undo finds the sentence by its text
//   latency      a fix that has not landed 2 s after its trigger is dropped. A review that went stale (a key arrived after its read) is retried
//                after `retryQuiet` with no key, with its own 2 s window and the model's answer it already has: not after the Pause length

import Foundation

extension LuskoWriterFlowCore {
    typealias ReviewCtx = (settings: LuskoWriterSettings, bundleID: String, pid: pid_t, mode: LuskoWriterMode, active: Bool)

    // MARK: triggers

    /// A buffered key in sentence mode: count words, remember the pause, and review at a sentence end.
    func sentenceTyped(_ typed: LuskoWriterTapCore.Typed) {
        guard typed.mode == .automatic || typed.mode == .sentenceEnd else { return }
        let generation = lock.withLock { () -> Int in
            if typed.wordFinished { wordsSinceReview += 1 }
            pauseGeneration += 1
            return pauseGeneration
        }
        if typed.finishedSentence { scheduleReview(.punctuation, after: LuskoWriterSentenceReview.punctuationDebounce) }
        // Sentence-end reviews at a sentence's end mark or Return only; a pause never starts a review in that mode. Automatic also reviews
        // after the pause length the panel shows ("Pause length"), so a short thinking pause in the middle of a sentence writes nothing.
        guard typed.mode == .automatic else { return }
        let pause = typed.settings.t3Pause
        modelQueue.asyncAfter(pause) { [weak self] in
            guard let self else { return }
            // No key since this timer was set. Whether there is anything to review is the TARGET's decision (three words in an unfinished
            // sentence, or a finished sentence not reviewed yet; a sentence reviewed already is skipped by its hash): a count of words
            // typed would miss a sentence typed while the one before it was being reviewed ("Whaat is your name. I like beees?").
            let due = self.lock.withLock { self.pauseGeneration == generation }
            if due { self.runReview(.pause, triggeredAt: self.clock()) }
        }
    }

    func scheduleReview(_ trigger: LuskoWriterReviewTrigger, after delay: TimeInterval) {
        let triggeredAt = clock()
        lock.withLock { reviewsDue += 1 }
        modelQueue.asyncAfter(delay) { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.reviewsDue -= 1 } }
            self.runReview(trigger, triggeredAt: triggeredAt)
        }
    }

    /// A stale review is asked again once no key has come for this long (STRIKE_LATENCY A1). Not the Pause length: that is what a thinking
    /// pause in mid sentence waits for, and solar.io's is 5 s.
    static let retryQuiet: TimeInterval = 0.4
    /// How many quiet checks a retry makes before it gives up (about 12 s of continuous typing); the next sentence end starts a new review.
    static let retryChecks = 30

    /// Review again after `retryQuiet` with no key. The 2 s window starts when the retry fires, so a retry is not dropped as too late, and
    /// the cached model answer (`reviewAnswers`) lets it write at once.
    func scheduleRetry() {
        lock.withLock { reviewsDue += 1 }
        retryCheck(attempt: 0)
    }

    private func retryCheck(attempt: Int) {
        let seen = tap.keyActivity().count
        modelQueue.asyncAfter(Self.retryQuiet) { [weak self] in
            guard let self else { return }
            // Typing went on: wait for another quiet stretch (`reviewsDue` stays counted across the chain).
            if self.tap.keyActivity().count != seen, attempt + 1 < Self.retryChecks { return self.retryCheck(attempt: attempt + 1) }
            defer { self.lock.withLock { self.reviewsDue -= 1 } }
            self.runReview(.punctuation, triggeredAt: self.clock())
        }
    }

    /// A sentence review is scheduled or running. The rewrite lane waits on this: one engine slot, and a review that queues behind a
    /// paragraph job times out and falls back to rules (RW0: 1684 ms against a 1.2 s budget).
    var reviewIsDue: Bool { lock.withLock { reviewsDue > 0 } }

    /// One line in the event file for a review: codes and numbers only, never the sentence (`chars` is its length).
    func logReview(_ outcome: String, app: String?, note: String? = nil, route: LuskoWriterWriteRoute? = nil, source: String? = nil,
                   trigger: String? = nil, phases: LuskoWriterReviewPhases? = nil, chars: Int? = nil) {
        eventLog?.record(.init(outcome: outcome, note: note, app: app, route: route.map { "\($0)" }, source: source, trigger: trigger,
                               phasesMs: phases?.milliseconds, chars: chars))
    }

    func skipReview(_ reason: LuskoWriterAutoSkip, bundleID: String? = nil, chars: Int? = nil, note: String? = nil) {
        logReview(reason.rawValue, app: bundleID, note: note, chars: chars)
        lock.withLock {
            autoStats.recordReviewNote(reason.rawValue)
            if let bundleID { autoStats.recordAppReview(bundleID, landed: false, reason: reason.rawValue) }
        }
        skipWord(reason, state: nil)
    }

    private func reviewKey(_ identity: LuskoWriterFieldIdentity, _ text: String) -> Int {
        var hasher = Hasher()
        hasher.combine(identity.pid)
        hasher.combine(identity.element)
        hasher.combine(text)
        return hasher.finalize()
    }

    /// Remembers a sentence (a hash, never the text) so the same one is not reviewed twice. Returns false when it was already known.
    private func forget(_ key: Int) {
        lock.withLock { reviewedKeys.removeAll { $0 == key } }
    }

    private func remember(_ key: Int) -> Bool {
        lock.withLock {
            if reviewedKeys.contains(key) { return false }
            reviewedKeys.append(key)
            if reviewedKeys.count > 96 { reviewedKeys.removeFirst(32) }
            return true
        }
    }

    // MARK: the review

    /// Most finished sentences back from the newest that one trigger will still look at.
    static let backfillSentences = 3

    /// Text typed in one burst (a paste-like run, a fast typist) finishes several sentences before the first trigger fires, and each
    /// trigger only names the NEWEST finished sentence: the ones before it would never be reviewed. After a sentence is reviewed, the one
    /// before it is reviewed too, until one was reviewed already (its hash is remembered) or there is none.
    func runReview(_ trigger: LuskoWriterReviewTrigger, triggeredAt: TimeInterval, earlier: Int = 0) {
        lock.withLock { reviewsDue += 1; reviewRan = false }
        defer { lock.withLock { reviewsDue -= 1 } }
        runReviewOnce(trigger, triggeredAt: triggeredAt, earlier: earlier)
        let ran = lock.withLock { reviewRan }
        if ran, earlier + 1 < Self.backfillSentences {
            lock.withLock { reviewsDue += 1 }
            modelQueue.async { [weak self] in
                guard let self else { return }
                defer { self.lock.withLock { self.reviewsDue -= 1 } }
                self.runReview(trigger == .returnKey ? .punctuation : trigger, triggeredAt: self.clock(), earlier: earlier + 1)
            }
        }
    }

    /// The profile style the automatic review follows for this app (nil for Improve). The writer folder sits beside the status file.
    func reviewStyle(for bundleID: String) -> LuskoWriterReviewStyle? {
        guard let writerDirectory = statusURL?.deletingLastPathComponent() else { return nil }
        return LuskoWriterProfileResolution.reviewStyle(forApp: bundleID, in: writerDirectory)
    }

    private func runReviewOnce(_ trigger: LuskoWriterReviewTrigger, triggeredAt: TimeInterval, earlier: Int) {
        let startedAt = clock()
        let ctx = tap.reviewContext()
        guard ctx.active, ctx.settings.automaticMode == .sentence, ctx.mode == .automatic || ctx.mode == .sentenceEnd else { return }
        let kind = LuskoWriterAutoGate.fieldKind(bundleID: ctx.bundleID, popupOpen: false, secureInput: tap.secureInputProbe())
        if let reason = LuskoWriterAutoGate.fieldSkip(kind) { return skipReview(reason, bundleID: ctx.bundleID) }
        // A field is always asked again. A learned `axRead == .no` is only a status for the Apps table: one read that found no focused
        // element (focus mid-switch, a window closing) used to latch TextEdit and Word off for good, since a skipped review never reads
        // and so never relearns. A field that really cannot be read still ends here, in `readForReview` below.
        writer.bundleIDForReads = ctx.bundleID

        // Keys counted before the read: a key typed after this point means the person kept typing while the review worked.
        let keysAtRead = tap.keyActivity().count
        let read: LuskoWriterWriter.ReviewRead
        switch writer.readForReview(pid: ctx.pid) {
        case .read(let found): read = found
        case .selection: return skipReview(.cursorDidNotStep, bundleID: ctx.bundleID)
        case .unavailable:
            let runs: Int = lock.withLock { unreadableRuns[ctx.bundleID, default: 0] += 1; return unreadableRuns[ctx.bundleID] ?? 0 }
            if runs == Self.unreadableThreshold { onUnreadableApp?(ctx.bundleID) }
            return skipReview(.axUnavailable, bundleID: ctx.bundleID, note: writer.lastSkipDetail)
        case .timedOut: return skipReview(.holdRanOut, bundleID: ctx.bundleID)
        }
        lock.withLock { unreadableRuns[ctx.bundleID] = 0 }
        // The field is the truth: a different element ends the session and the shadow follows the field, before anything else.
        _ = tap.reconcileSession(identity: read.identity, fieldTail: read.before, relaxed: writer.keyWriteApp(ctx.bundleID))
        var found = LuskoWriterSentenceReview.target(in: read.before, trigger: trigger)
        for _ in 0..<earlier {
            guard let t = found else { break }
            // The finished sentence before this one: the text up to where this one starts, which ends at the earlier sentence's mark.
            let units = Array(read.before.utf16)
            let cut = String(decoding: units[0..<min(t.start, units.count)], as: UTF16.self)
            found = LuskoWriterSentenceReview.target(in: cut, trigger: .punctuation)
        }
        guard let target = found else {
            debugNote?("review \(trigger.rawValue): no target in a field of \(read.before.utf16.count) units")
            return
        }
        // An object (an image, a mention chip, an attachment) inside the sentence is one U+FFFC that no text edit can reproduce: not reviewed.
        guard !target.text.contains("\u{FFFC}") else {
            debugNote?("review \(trigger.rawValue): an object inside the sentence")
            return skipReview(.objectInSentence, bundleID: ctx.bundleID)
        }
        // A sentence reviewed already does not end the walk back: the one before it may not have been.
        lock.withLock { reviewRan = true }
        guard remember(reviewKey(read.identity, target.text)) else {
            debugNote?("review \(trigger.rawValue): the sentence was reviewed already")
            return
        }
        let key = reviewKey(read.identity, target.text)
        let reviewStart = clock()
        var phases = LuskoWriterReviewPhases(wait: max(0, startedAt - triggeredAt), read: max(0, reviewStart - startedAt))
        let result: LuskoWriterReviewResult
        let env = environment()
        let style = reviewStyle(for: ctx.bundleID)
        let cacheKey = LuskoWriterReviewCache.key(sentence: target.text, shape: LuskoWriterReviewCache.shape(
            dialect: ctx.settings.dialect.rawValue, commas: ctx.settings.commas, capitals: ctx.settings.t2Enabled,
            fallbackRules: ctx.settings.reviewFallbackRules, prompt: "\(LuskoWriterL2.mode)|\(style.map { "\($0.strength)" } ?? "")|" + LuskoWriterL2.system(style: style), reverted: env.revertedWords))
        if let answered = lock.withLock({ reviewCache.result(for: cacheKey) }) {
            // The model answered this exact sentence before (a stale write that is retried, a re-trigger, another field): no second call.
            result = answered
            lock.withLock { autoStats.recordReviewCacheHit() }
            debugNote?("review \(trigger.rawValue): the earlier answer for this sentence is used again")
        } else {
            let options = LuskoWriterSentenceReview.options(settings: ctx.settings, env: env)
            let timed = env.engineReady ? env.engine.map { LuskoWriterTimedEngine(inner: $0, clock: clock) } : nil
            result = LuskoWriterSentenceReview.review(target, options: options, spell: spell, engine: timed,
                                                      useRulesFallback: ctx.settings.reviewFallbackRules, timeout: max(1.2, timed?.timeoutFloor ?? 0),
                                                      wordsOnly: !ctx.settings.t2Enabled, style: style, now: clock)
            phases.engine = timed?.elapsed ?? 0
            lock.withLock {
                reviewCache.store(result, for: cacheKey)
                autoStats.recordReview(modelCalled: result.modelCalled, rulesOnly: result.rulesOnly, refused: result.refusedBy != nil && result.modelCalled)
                if let code = result.refusedBy, result.modelCalled { autoStats.recordReviewRefusal(code) }
            }
            writeStatus()
        }
        let reviewEnd = clock()
        phases.rules = max(0, reviewEnd - reviewStart - phases.engine)
        let source = result.rulesOnly ? "rules" : "model"
        guard result.text != target.text, let span = LuskoWriterSentenceReview.span(from: target.text, to: result.text) else {
            logReview(result.refusedBy != nil && result.modelCalled ? "refused" : "unchanged", app: ctx.bundleID, note: result.refusedBy, source: source,
                      trigger: trigger.rawValue, phases: phases, chars: target.text.count)
            return
        }
        // Where the sentence starts in the field, as read: the write accepts the sentence at exactly that place and no other.
        let fieldStart = read.caret - read.before.utf16.count + target.start
        // L2 v2 routing by size: a LARGE change is an offer the writer accepts with a key, never an edit behind their back.
        if result.offer {
            logReview("offered", app: ctx.bundleID, source: source, trigger: trigger.rawValue, phases: phases, chars: target.text.count)
            return presentReviewOffer(ctx: ctx, target: target, result: result.text, span: span, fieldStart: fieldStart, changedWords: result.changedWords,
                                      reviewKey: reviewKey(read.identity, target.text))
        }
        guard clock() - triggeredAt <= LuskoWriterSentenceReview.dropAfter else {
            forget(reviewKey(read.identity, target.text))
            // An answer that came this late is not kept: the next review of the sentence asks again, as it always did (a model that is
            // that slow is cold, and a fix that appears seconds after the sentence reads as text moving under the typist).
            lock.withLock { reviewRan = false; reviewCache.remove(cacheKey) }
            return skipReview(.reviewTooLate, bundleID: ctx.bundleID, chars: target.text.count)
        }
        let landed = commitReview(ctx: ctx, identity: read.identity, sentence: target.text, result: result.text, span: span, fieldStart: fieldStart,
                         triggeredAt: triggeredAt, label: trigger.rawValue, keysAtRead: keysAtRead, phases: phases,
                         carry: (read.before, read.caret - read.before.utf16.count))
        // A fix that did not land (typing went on, the field changed) leaves the sentence unreviewed: a later trigger tries it again, and
        // the sentence cache gives it the answer this one got.
        if !landed {
            if lock.withLock({ reviewRetryable }) { forget(key) }
            lock.withLock { reviewRan = false }
        }
    }

    /// The transaction. Real keys wait from here until the write has landed and been read back. Returns whether it landed.
    @discardableResult
    func commitReview(ctx: ReviewCtx, identity: LuskoWriterFieldIdentity, sentence: String, result resultText: String,
                      span: LuskoWriterReviewSpan, fieldStart readStart: Int, triggeredAt: TimeInterval, label: String, keysAtRead: Int? = nil,
                      phases: LuskoWriterReviewPhases? = nil, carry: (text: String, start: Int)? = nil) -> Bool {
        var fieldStart = readStart
        let commitStart = clock()
        guard let finish = openWriteHold() else { skipReview(.anotherFixOwnsKeyboard, bundleID: ctx.bundleID, chars: sentence.count); return false }
        // THE CORRECTION NEVER MOVES THE CARET OFF WHAT IS BEING TYPED. The write selects the finished sentence (behind the caret), replaces
        // it and puts the caret back; during that, and in any app that applies selection writes a moment late, a key typed meanwhile can
        // land in the sentence just fixed, or the caret can be left there. So a review whose person typed after it read the field does not
        // write: it is asked again once typing pauses, from a fresh read.
        // A2: with `writeWhileTyping` the write goes ahead: `writeSpan` finds the sentence again at its place behind the caret (a key typed
        // after it moves the caret, not the sentence), the keys typed from this hold on wait, and a sentence that changed is `.stale`.
        if !ctx.settings.writeWhileTyping, let keysAtRead, tap.keyActivity().count != keysAtRead {
            finish()
            lock.withLock { reviewRetryable = true; autoStats.recordReviewStale(typing: true) }
            skipReview(.reviewStale, bundleID: ctx.bundleID, chars: sentence.count)
            scheduleRetry()
            return false
        }
        let writeStart = clock()
        let outcome = writer.writeSpan(bundleID: ctx.bundleID, pid: ctx.pid, sentence: sentence, span: span.range, replacement: span.new,
                                       probe: tap.shadowTail(10), expectedStart: fieldStart, lastKeyAt: tap.keyActivity().lastAt, automatic: label != "offer",
                                       carry: carry)
        let writeSeconds = max(0, clock() - writeStart)
        if let note = debugNote { note("review write \(outcome) trigger \(label) sentence \"\(sentence)\" -> \"\(resultText)\"") }
        guard case .landed = outcome else {
            finish()
            lock.withLock {
                switch outcome {
                case .stale, .selection, .lagging, .timedOut, .caretNotAtEnd: reviewRetryable = true
                default: reviewRetryable = false
                }
            }
            switch outcome {
            case .stale:
                lock.withLock { autoStats.recordReviewStale(typing: false) }
                skipReview(.reviewStale, bundleID: ctx.bundleID, chars: sentence.count, note: writer.lastSkipDetail)
            case .selection: skipReview(.cursorDidNotStep, bundleID: ctx.bundleID, chars: sentence.count)
            case .lagging: skipReview(.fieldLagging, bundleID: ctx.bundleID, chars: sentence.count)
            case .unavailable: skipReview(.axUnavailable, bundleID: ctx.bundleID, chars: sentence.count, note: writer.lastSkipDetail)
            case .timedOut: skipReview(.holdRanOut, bundleID: ctx.bundleID, chars: sentence.count, note: writer.lastSkipDetail)
            case .failed: writeFailed(bundleID: ctx.bundleID); skipReview(.fieldDidNotReadBack, bundleID: ctx.bundleID, chars: sentence.count)
            case .focusMoved: skipReview(.focusMoved, bundleID: ctx.bundleID, chars: sentence.count)
            case .caretNotAtEnd: skipReview(.caretNotAtEnd, bundleID: ctx.bundleID, chars: sentence.count, note: writer.lastSkipDetail)
            case .landed: break
            }
            return false
        }
        // Landed and read back. An edit before the sentence may have moved it: everything below (the undo record, the red line) goes by
        // where it stood when written.
        if case .landed(let landed) = outcome, landed.carried != 0 {
            fieldStart += landed.carried
            lock.withLock { autoStats.recordReviewCarried() }
        }
        // The shadow (the key log) follows, the same sentence is not reviewed again, and ONE undo record covers it.
        tap.applyReview(before: sentence, after: resultText)
        _ = remember(reviewKey(identity, resultText))
        let edits = (LuskoWriterAlignment.edits(from: sentence, to: resultText) ?? []).filter { $0.kind.changesWords }
        let changed = edits.map(\.old)
        let spanAfter = span.range.lowerBound..<(span.range.lowerBound + span.new.utf16.count)
        tap.storeUndo(LuskoWriterUndoRecord(
            pid: ctx.pid, bundleID: ctx.bundleID, method: .axRange, before: span.old, after: span.new, anchor: 0, at: clock(),
            changedWords: changed, elementID: writer.focusedElementID(pid: ctx.pid, budget: Self.elementBudget),
            span: LuskoWriterUndoSpan(sentenceAfter: resultText, fieldStart: fieldStart, range: spanAfter, before: span.old)))
        // CHROMIUM red line: measured NOW, while real keys still wait (the rich-editor path selects the word for a moment). Only valid rects
        // are kept; a span that has none is left to the asynchronous field check (plain fields, whose geometry may still be waking up).
        let keyApp = writer.keyWriteApp(ctx.bundleID)
        // Selecting a word to measure it moves the caret, and a WebKit or native editor applies that late: only the Chromium family is measured so.
        let selectToMeasure = writer.measureBySelection(ctx.bundleID)
        let lineOn = LuskoWriterStrikeLine.isEnabled(ctx.settings)
        var measured = [(rect: CGRect, text: String)]()
        var unmeasured = LuskoWriterSentenceReview.lineSpans(original: sentence, fixed: resultText, fieldStart: fieldStart)
        if keyApp, lineOn {
            if label == "offer" {
                let words = LuskoWriterText.words(in: resultText)
                if let first = words.first, let last = words.last {
                    let ends = [first, last].map { (range: NSRange(location: fieldStart + $0.range.lowerBound, length: $0.range.count), text: $0.text) }
                    let got = writer.validatedWordRects(pid: ctx.pid, spans: ends, selectToMeasure: selectToMeasure)
                    if !got.selectionRestored { debugNote?("review line: the selection could not be confirmed back") }
                    if let a = got.rects[0], let b = got.rects[1], abs(a.minY - b.minY) < max(a.height, b.height) / 2, b.maxX > a.minX {
                        measured = [(CGRect(x: a.minX, y: min(a.minY, b.minY), width: b.maxX - a.minX, height: max(a.height, b.height)), resultText)]
                    }
                }
            } else if !unmeasured.isEmpty {
                let got = writer.validatedWordRects(pid: ctx.pid, spans: unmeasured.map { (range: $0.range, text: $0.text) }, selectToMeasure: selectToMeasure)
                if !got.selectionRestored { debugNote?("review line: the selection could not be confirmed back") }
                measured = zip(got.rects, unmeasured).compactMap { pair in pair.0.map { (rect: $0, text: pair.1.text) } }
                unmeasured = zip(got.rects, unmeasured).filter { $0.0 == nil }.map(\.1)
            }
        }
        finish()
        let landedAt = clock()
        var landedPhases = phases
        landedPhases?.write = writeSeconds
        landedPhases?.hold = max(0, landedAt - commitStart - writeSeconds)
        landedPhases?.endToEnd = landedAt - triggeredAt
        landedPhases?.keyHold = landedAt - commitStart
        var route: LuskoWriterWriteRoute?
        if case .landed(let landed) = outcome { route = landed.route }
        logReview("landed", app: ctx.bundleID, route: route, trigger: label, phases: landedPhases, chars: sentence.count)
        lock.withLock {
            autoStats.recordReviewLanded()
            autoStats.recordAppReview(ctx.bundleID, landed: true)
            latency.record(seconds: landedAt - triggeredAt)
            // Track 0: the phases of this review. `hold` is everything in the transaction that was not the write itself.
            if var phases {
                phases.write = writeSeconds
                phases.hold = max(0, landedAt - commitStart - writeSeconds)
                phases.endToEnd = landedAt - triggeredAt
                phases.keyHold = landedAt - commitStart
                lastReviewPhases = phases
                phaseWindow.record(phases)
            }
        }
        noteFix(before: sentence, line: resultText, words: changed, bundleID: ctx.bundleID)
        if ctx.settings.hud {
            showHUD(title: LuskoWriterStrings.hudFixed(resultText, from: sentence), detail: LuskoWriterStrings.hudRevertDetail, seconds: ctx.settings.noteSeconds)
        }
        // The red line marks the changed words only, by their place in the field (not by the caret, which has moved on). The write read
        // back before this point; the Live side checks the field again and draws nothing when it cannot say where the word is.
        if !measured.isEmpty { showReviewLineRects(settings: ctx.settings, rects: measured) }
        if label == "offer" {
            if measured.isEmpty { showReviewSentenceLine(settings: ctx.settings, pid: ctx.pid, fieldStart: fieldStart, text: resultText) }
        } else if !unmeasured.isEmpty {
            showReviewLines(settings: ctx.settings, pid: ctx.pid, spans: unmeasured)
        }
        writeStatus()
        return true
    }

    // MARK: larger changes are offers

    /// What a pending review offer needs to be applied later: the sentence as read, the span to replace, and where it sits in the field.
    struct ReviewOfferRecord {
        var ctx: ReviewCtx
        var sentence: String
        var result: String
        var span: LuskoWriterReviewSpan
        var fieldStart: Int
        /// The reviewed-sentence hash of this offer's sentence: forgotten when the offer is typed past or blocked (guard audit E5).
        var reviewKey: Int?
    }

    /// An offer for a reviewed sentence ended without being accepted. Typed past, a caret move, a click, a focus change, or an offer that
    /// could not be shown (`kind` nil) forgets the sentence's reviewed hash, so a later review looks at it again; Escape (a no) and a
    /// lapsed offer keep it. Counts and hashes only, no text.
    func reviewOfferEnded(key: String, kind: LuskoWriterOfferDismissal?) {
        let record = lock.withLock { reviewOffers.removeValue(forKey: key) }
        guard let record, let reviewKey = record.reviewKey else { return }
        switch kind {
        case .escape?, .expired?: return
        default: forget(reviewKey)
        }
    }

    func presentReviewOffer(ctx: ReviewCtx, target: LuskoWriterReviewTarget, result: String,
                            span: LuskoWriterReviewSpan, fieldStart: Int, changedWords: Int, reviewKey: Int? = nil) {
        guard let present = onReviewOffer else { return skipReview(.reviewOffered, bundleID: ctx.bundleID) }
        let key = LuskoWriterRewriteSuppression.key(for: target.text)
        lock.withLock {
            reviewOffers[key] = ReviewOfferRecord(ctx: ctx, sentence: target.text, result: result, span: span, fieldStart: fieldStart, reviewKey: reviewKey)
            autoStats.recordReviewOffered()
        }
        let offer = LuskoWriterPendingOffer(bundleID: ctx.bundleID, pid: ctx.pid, line: target.text, range: 0..<target.text.utf16.count,
                                            original: target.text, rewritten: result, profileID: Self.reviewOfferProfile, key: key)
        present(offer, ctx.settings, fieldStart)
        writeStatus()
    }

    static let reviewOfferProfile = "strike-review"

    /// The accept key was pressed on a review offer: the same transaction as an automatic review, from the field as it is NOW (stale = nothing).
    @discardableResult
    func applyReviewOffer(_ offer: LuskoWriterPendingOffer) -> Bool {
        guard let record = lock.withLock({ reviewOffers.removeValue(forKey: offer.key) }) else { return false }
        let identity = writer.observeField(pid: record.ctx.pid)?.identity
        guard let identity else { skipReview(.axUnavailable); return false }
        return commitReview(ctx: record.ctx, identity: identity, sentence: record.sentence, result: record.result, span: record.span,
                            fieldStart: record.fieldStart, triggeredAt: clock(), label: "offer")
    }

    // MARK: undo

    /// Cmd-Z or the panel's Undo of a review: find the sentence by its text, put the span back, read back. Hands the key back on any doubt.
    func revertSpan(_ record: LuskoWriterUndoRecord, span: LuskoWriterUndoSpan) -> Bool {
        guard let finish = openWriteHold() else { return false }
        let outcome = writer.writeSpan(bundleID: record.bundleID, pid: record.pid, sentence: span.sentenceAfter, span: span.range,
                                       replacement: span.before, probe: tap.shadowTail(10), expectedStart: span.fieldStart,
                                       lastKeyAt: tap.keyActivity().lastAt,
                                       budget: LuskoWriterDeadline.manual)
        guard case .landed = outcome else {
            if case .failed = outcome { writeFailed(bundleID: record.bundleID) }
            finish()
            return false
        }
        let units = Array(span.sentenceAfter.utf16)
        let restored = String(decoding: units[0..<span.range.lowerBound], as: UTF16.self) + span.before
            + String(decoding: units[span.range.upperBound...], as: UTF16.self)
        tap.applyReview(before: span.sentenceAfter, after: restored)
        // The restored sentence is what the person chose by undoing: it is not reviewed again.
        if let identity = writer.observeField(pid: record.pid)?.identity { _ = remember(reviewKey(identity, restored)) }
        finish()
        showHUD(title: LuskoWriterStrings.hudUndone, detail: LuskoWriterStrings.hudUndoneDetail, seconds: Self.hudFlashSeconds)
        tap.mainAsync { [weak self] in self?.onLastFix?(nil) }
        offerDictionary(after: record)
        return true
    }
}

/// The rewrite lane gives way to a sentence review (guard audit F11): one engine slot, the review first. Bounded, so a counter that is
/// somehow stuck cannot hold a rewrite back for more than `maxWaitSeconds`.
enum LuskoWriterReviewYield {
    static let pollSeconds: TimeInterval = 0.15
    static let maxWaitSeconds: TimeInterval = 4
    static func shouldWait(reviewDue: Bool, attempts: Int) -> Bool {
        reviewDue && Double(attempts) * pollSeconds < maxWaitSeconds
    }
}

/// Times the model calls of one review (Track 0). Used on the model queue by one review at a time.
final class LuskoWriterTimedEngine: LuskoWriterCompleting {
    private let inner: LuskoWriterCompleting
    private let clock: () -> TimeInterval
    private(set) var elapsed: TimeInterval = 0
    init(inner: LuskoWriterCompleting, clock: @escaping () -> TimeInterval) { self.inner = inner; self.clock = clock }
    var timeoutFloor: TimeInterval { inner.timeoutFloor }
    func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        let start = clock()
        defer { elapsed += max(0, clock() - start) }
        return inner.complete(request, timeout: timeout)
    }
}
