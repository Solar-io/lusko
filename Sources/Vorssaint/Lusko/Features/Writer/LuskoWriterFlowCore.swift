// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2, §5.5, §5.6). TEST-LINKED. Sentence-end and Automatic mode end to end: the glue between the
// tap (which swallows and replays), the pure planner (which decides), the AX-verified writer (which types) and the undo book. Taken out of
// `Live/LuskoWriterFlow.swift` so the simulated host drives the REAL code; the live `LuskoWriterFlow` subclass adds the screen (HUD, red
// lines, offers, the rewrite lane) and the status file through the `show*`/`writeStatus` hooks, which do nothing here.
//
//   T1 Return : the tap swallowed a Return and called `onHold`. A worker plans the fix on the shadow line and, when
//               there is one, types it through the verified key plan; then it releases the Return (or, ask-first,
//               leaves it for the user's second press). A 250 ms watchdog on a separate queue delivers the Return no
//               matter what, unless the fix is already being typed.
//   T2        : terminator + space, applied only where AX confirms the buffer, by the same writer.
//   T3        : after a pause, the full pipeline runs speculatively and its result is cached for T1/T2.
//   Cmd-Z     : the tap hands back a fresh record; the worker types the inverse plan. If that fails the Cmd-Z is given
//               back to the app so it is never simply lost.
//
// Everything here runs OFF the main thread (the tap thread only schedules) on `LuskoWriterWorkQueue`s. Only counts and timings are kept.

import Carbon.HIToolbox
import Foundation
import os

/// The engine as the flow needs it: a completer that says whether it is ready right now (one model, one slot).
protocol LuskoWriterEngineProcessing: LuskoWriterCompleting {
    var isReady: Bool { get }
}

class LuskoWriterFlowCore {
    /// §5.2: the longest a Return is ever held.
    static let holdCap: TimeInterval = 0.25
    static let hudFlashSeconds: TimeInterval = 1.6

    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "LuskoWriterFlow")

    let tap: LuskoWriterTapCore
    let writer: LuskoWriterWriter
    let dictionary: LuskoWriterDictionaryStore
    let statusURL: URL?
    let spell: LuskoWriterSpellChecking
    let queues: LuskoWriterFlowQueues
    let clock: () -> TimeInterval

    var holdQueue: LuskoWriterWorkQueue { queues.hold }
    var probeQueue: LuskoWriterWorkQueue { queues.probe }
    var queue: LuskoWriterWorkQueue { queues.flow }
    var watchdogQueue: LuskoWriterWorkQueue { queues.watchdog }
    var t3Queue: LuskoWriterWorkQueue { queues.t3 }
    var modelQueue: LuskoWriterWorkQueue { queues.model }

    let lock = NSLock()
    var engine: LuskoWriterEngineProcessing?
    var cache = LuskoWriterFixCache()
    var stats = LuskoWriterHoldStats()
    /// WPW-7 delta: the A4 counters and the A1 latency window. Counts and timings only, never text.
    var autoStats = LuskoWriterAutoStats()
    /// The timeline file (`strike-events.jsonl`); nil in tests that do not look at it. Queued writes only, never on the key path.
    var eventLog: LuskoWriterEventLog?
    /// Called (off the main thread) once an app has failed `unreadableThreshold` reviews in a row because its field cannot be read. The
    /// service asks the person whether to turn Strike off for that app; nothing is switched off without that answer.
    var onUnreadableApp: ((String) -> Void)?
    static let unreadableThreshold = 3
    var unreadableRuns: [String: Int] = [:]
    var latency = LuskoWriterBoundaryLatency()
    /// Track 0 (under `lock`): the phases of the last landed review, and a window of recent ones.
    var lastReviewPhases: LuskoWriterReviewPhases?
    var phaseWindow = LuskoWriterPhaseWindow()
    /// The model's answer per sentence (under `lock`), for the retry after a stale write (A1) and for any later review of the same sentence
    /// (a re-trigger, another field). Keyed by the exact text and what shapes the answer; emptied when the engine or the dictionary changes.
    var reviewCache = LuskoWriterReviewCache()
    /// Apps where the last write did not read back: the next word there is skipped once.
    var lastFixFailed = Set<String>()
    /// T3: the generation of the newest scheduled preparation; an older one finds itself superseded.
    var t3Generation = 0
    /// Words already on the session ignore list the last time a revert looked, so the SECOND revert of a word (the moment
    /// it joins the list, §5.5) is the one that offers "Add to dictionary".
    var knownIgnored = Set<String>()
    /// SENTENCE REVIEW (under `lock`): sentences already reviewed or just fixed (a hash per sentence and field, never the text), the
    /// words finished since the last review, and the generation of the newest pause timer.
    var reviewedKeys = [Int]()
    /// Set when a review reached the model/rules step (a sentence was actually reviewed), read by the burst back-fill in `runReview`.
    var reviewRan = false
    /// The last review write failed for a reason that passes (typing went on, the field lagged): the sentence is tried again later.
    var reviewRetryable = false
    /// Reviews scheduled or running (under `lock`): the rewrite lane does not start a job while this is above zero (guard audit F11).
    var reviewsDue = 0
    var wordsSinceReview = 0
    var pauseGeneration = 0
    /// Review offers waiting for the accept key, by the sentence's key (under `lock`).
    var reviewOffers = [String: ReviewOfferRecord]()
    /// Set by the live side: show the offer (offer, settings, where the sentence starts in the field).
    var onReviewOffer: ((LuskoWriterPendingOffer, LuskoWriterSettings, Int) -> Void)?
    /// The last skip reasons with the time they happened (codes only, never text): `writer status` and the simulated host read them.
    /// Test seam: a one-line account of a decision, with the text involved. Nil in the app, so nothing typed is ever formatted or logged.
    var debugNote: ((String) -> Void)?
    private(set) var skipLog = [(at: TimeInterval, reason: LuskoWriterAutoSkip)]()

    /// Three undos of a sentence's rewrite suppress it (plan 2.5's rule, for sentences).
    let rewriteSuppression = LuskoWriterRewriteSuppression()

    /// Whether a completion menu, candidate bar or predictive-text pop-up is on screen (§5.6). Asked on a worker, never the tap.
    var popupProbe: (_ frontPID: pid_t) -> Bool = { _ in false }

    /// WPW-8 (main thread): the last fix for the panel, or nil when it was undone. Words and line stay in memory only.
    var onLastFix: ((LuskoWriterLastFix?) -> Void)?
    /// WPW-8 (main thread): the word to offer for the dictionary after a fix of it was reverted twice.
    var onDictionaryOffer: ((String) -> Void)?

    init(tap: LuskoWriterTapCore, writer: LuskoWriterWriter, dictionary: LuskoWriterDictionaryStore, statusURL: URL?,
         spell: LuskoWriterSpellChecking, queues: LuskoWriterFlowQueues = .live(),
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.tap = tap
        self.writer = writer
        self.dictionary = dictionary
        self.statusURL = statusURL
        self.spell = spell
        self.queues = queues
        self.clock = clock
    }

    // MARK: screen and status hooks (the live subclass draws; the core does nothing)

    /// Test seam: every note the flow asks the screen for, with the seconds it asks it to stay. The live subclass draws it.
    var noteLog: ((_ title: String, _ seconds: TimeInterval) -> Void)?
    func showHUD(title: String, detail: String, seconds: TimeInterval) { noteLog?(title, seconds) }
    func hideHUD() {}
    /// A word fix landed: the red line over `length` UTF-16 units at `start` of `bufferAfter`.
    func showWordLine(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, start: Int, length: Int, text: String) {}
    /// SENTENCE REVIEW landed: draw the red line over each changed word, by its place in the field. Called only after the write read back.
    func showReviewLines(settings: LuskoWriterSettings, pid: Int32, spans: [LuskoWriterSentenceReview.LineSpan]) {
        onReviewLines?(spans)
    }
    /// An ACCEPTED OFFER landed (a large change, the rewrite class): the red line runs under the whole sentence, first letter to last
    /// (design decision 5), by its place in the field. Live draws it; the default (and the tests) record the request.
    func showReviewSentenceLine(settings: LuskoWriterSettings, pid: Int32, fieldStart: Int, text: String) {
        onReviewSentenceLine?((fieldStart, text))
    }
    var onReviewSentenceLine: (((Int, String)) -> Void)?
    /// CHROMIUM: lines whose places were measured (and validated) while input was held. Live draws them as given; the default (and the
    /// tests) record the rects.
    func showReviewLineRects(settings: LuskoWriterSettings, rects: [(rect: CGRect, text: String)]) {
        onReviewLineRects?(rects.map(\.rect))
    }
    var onReviewLineRects: (([CGRect]) -> Void)?
    /// Test seam: the spans the review asked a line for.
    var onReviewLines: (([LuskoWriterSentenceReview.LineSpan]) -> Void)?
    /// T2 wrote edits to a finished sentence: a line over each changed word, a comma and the end mark.
    func showTerminatorLines(for edits: [LuskoWriterEdit], settings: LuskoWriterSettings, pid: Int32, bufferAfter: String) {
        let requests = LuskoWriterStrikeLine.terminatorLineRequests(for: edits)
        guard !requests.isEmpty else { return }
        showLineRequests(settings: settings, pid: pid, bufferAfter: bufferAfter, requests: requests)
    }
    /// Draw these lines, one per request, each at its place in `bufferAfter`. Live draws them; the default (and the tests) record the request.
    func showLineRequests(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, requests: [LuskoWriterStrikeLine.LineRequest]) {
        onLineRequests?(requests)
    }
    var onLineRequests: (([LuskoWriterStrikeLine.LineRequest]) -> Void)?
    /// Cmd-Z or the panel's Undo restored the typed text.
    func showUndoLine(_ record: LuskoWriterUndoRecord) {}
    func writeStatus() {}
    /// Every buffered key (the offer and the rewrite lane restart their timers here).
    func didType(_ typed: LuskoWriterTapCore.Typed) {}
    /// Extra wiring the live subclass needs (the cancel-lines callback).
    func attachScreen() {}

    func attachCore() {
        tap.holdsReturns = true
        tap.onReturnPassed = { [weak self] _ in self?.scheduleReview(.returnKey, after: LuskoWriterSentenceReview.returnDelay) }
        tap.onHold = { [weak self] held in self?.begin(held) }
        tap.onTyped = { [weak self] typed in self?.typed(typed) }
        tap.onUndo = { [weak self] record in self?.revert(record) }
        tap.onAskEnded = { [weak self] in self?.hideHUD() }
        attachScreen()
    }

    /// The dictionary changed: a cached full-pipeline result may hold a decision made under the old one.
    func dictionaryChanged() {
        lock.withLock { cache.removeAll(); reviewCache.removeAll() }
    }


    func setEngine(_ new: LuskoWriterEngineProcessing?) {
        lock.withLock {
            engine = new
            cache.removeAll()
            reviewCache.removeAll()
        }
    }

    var snapshotStats: LuskoWriterHoldStats { lock.withLock { stats } }

    // MARK: environment

    func environment() -> LuskoWriterFlowEnvironment {
        let (engine, cache) = lock.withLock { (self.engine, self.cache) }
        let ready = engine?.isReady ?? false
        var env = LuskoWriterFlowEnvironment(spell: spell, engine: ready ? engine : nil, engineReady: ready)
        env.dictionary = dictionary.snapshot
        env.revertedWords = env.dictionary.revertedWords(session: tap.ignoredWords)
        env.cache = cache
        return env
    }

    // MARK: T1

    func begin(_ held: LuskoWriterTapCore.HeldReturn) {
        // The watchdog is its own queue: a worker stuck in the engine or in AX must not be able to delay it.
        watchdogQueue.asyncAfter(Self.holdCap) { [weak self] in self?.watchdog(held) }
        // The pop-up question starts now and is collected by the worker: it overlaps the Accessibility calls.
        let answer = LuskoWriterPendingAnswer<Bool>()
        probeQueue.async { [weak self] in answer.set(self?.popupProbe(held.pid) ?? false) }
        holdQueue.async { [weak self] in self?.run(held, popup: answer) }
    }

    func watchdog(_ held: LuskoWriterTapCore.HeldReturn) {
        var ownEnd: TimeInterval?
        guard tap.releaseHold(held, outcome: .sendReturn, watchdog: true, posted: { ownEnd = self.clock() }) else { return }
        record(held, usedEngine: false, result: .watchdog, ownEnd: ownEnd)
    }

    func milliseconds(since start: TimeInterval) -> Double {
        (clock() - start) * 1000
    }

    /// I-L: `ownEnd` is when Strike was done (the Return posted, or the release won when none is posted). Strike's own time runs
    /// from the swallowed Return to there; what follows, until the tap has seen the Return come back, is the app catching up,
    /// and is recorded apart so the gate never blames Strike for another app's backlog.
    func record(_ held: LuskoWriterTapCore.HeldReturn, usedEngine: Bool, result: LuskoWriterHoldStats.Result, ownEnd: TimeInterval?,
                        appWait: TimeInterval = 0) {
        let end = clock()
        let total = ((ownEnd ?? end) - held.started) * 1000
        // Strike's own time leaves out what it spent waiting on the other app: Accessibility calls it answers and the polls
        // while the field caught up. That, and the Return's trip back to the tap, is the catch-up.
        let own = max(0, total - appWait * 1000)
        let catchUp = appWait * 1000 + max(0, (end - (ownEnd ?? end)) * 1000)
        lock.withLock {
            stats.record(milliseconds: own, usedEngine: usedEngine, result: result, catchUpMilliseconds: catchUp, totalMilliseconds: total)
        }
        writeStatus()
    }

    func run(_ held: LuskoWriterTapCore.HeldReturn, popup: LuskoWriterPendingAnswer<Bool>) {
        // Already delivered by the watchdog while this job waited its turn.
        guard tap.hold.phase == .holding else { return }
        // A covered app's panel holds the focus: the Return goes on untouched, and the line is neither read nor sent.
        if tap.refreshFocusOwner() {
            _ = tap.releaseHold(held, outcome: .sendReturn)
            return
        }
        let runner = LuskoWriterHoldRunner(writer: writer, cap: Self.holdCap)
        var ownEnd: TimeInterval?
        let report = runner.run(
            held, env: environment(),
            // No answer in 50 ms counts as a pop-up: the Return goes through untouched, which is never wrong.
            popupOpen: { popup.wait(timeout: 0.05, fallback: true) },
            beginWriting: { [tap] id in tap.hold.beginWriting(id) },
            release: { [tap] outcome, restore in
                tap.releaseHold(held, outcome: outcome, restoreShadow: restore, posted: { ownEnd = self.clock() })
            },
            storeUndo: { [self] record in tap.storeUndo(withElement(record)) },
            clearUndo: { [tap] in tap.clearUndo() })
        guard let report else { return }
        record(held, usedEngine: report.usedEngine, result: report.result, ownEnd: ownEnd, appWait: report.appWaitSeconds)
        switch report.note {
        case .none:
            break
        case .askHeld(let line):
            noteFix(before: report.original, line: line, words: report.changedWords, bundleID: held.bundleID)
            showHUD(title: LuskoWriterStrings.hudFixed(line, from: report.original), detail: LuskoWriterStrings.hudAskDetail,
                    seconds: held.settings.waitingSeconds)
        case .fixedAndSent(let line):
            noteFix(before: report.original, line: line, words: report.changedWords, bundleID: held.bundleID)
            if held.settings.hud {
                showHUD(title: LuskoWriterStrings.hudFixed(line, from: report.original), detail: LuskoWriterStrings.hudSentDetail,
                        seconds: held.settings.noteSeconds)
            }
        }
    }

    // MARK: T2 and T3

    func typed(_ typed: LuskoWriterTapCore.Typed) {
        if typed.settings.automaticMode == .sentence {
            didType(typed)
            sentenceTyped(typed)
            return
        }
        scheduleT3(typed)
        didType(typed)
        if typed.wordFinished, typed.mode == .automatic {
            // A1: the interval runs from the boundary key to the corrected word on screen. The signpost begins here, microseconds
            // after the key, and ends in `commitWord` (or with the skip reason).
            let state = Self.signposter.beginInterval("wordFix", id: Self.signposter.makeSignpostID())
            scheduleWord(typed, state: state, after: LuskoWriterAutoTiming.debounce)
        }
        guard typed.finishedSentence, typed.settings.t2Enabled,
              typed.mode == .automatic || typed.mode == .sentenceEnd else { return }
        queue.async { [weak self] in self?.terminator(typed) }
    }

    /// Opens the write hold (invariant I3): from here until the returned closure runs, real keys wait and arrive after the write. Nil when
    /// something else owns the keyboard. The closure is safe to call twice.
    func openWriteHold() -> (() -> Void)? {
        guard let id = tap.hold.beginWrite() else { return nil }
        var done = false
        return { [tap] in
            guard !done else { return }
            done = true
            tap.finishWrite(id)
        }
    }

    /// After a write that really failed (the app refused it, or it did not read back) the shadow no longer says what the field holds.
    func writeFailed(bundleID: String) {
        lock.withLock { _ = lastFixFailed.insert(bundleID) }
        tap.resetShadow(.ownPostedKey)
    }

    func terminator(_ typed: LuskoWriterTapCore.Typed) {
        guard tap.shadowEquals(typed.text), !tap.hold.isHolding else { return }
        let env = environment()
        guard let fix = LuskoWriterTerminatorPlanner.plan(shadowText: typed.text, settings: typed.settings, env: env,
                                                          automatic: typed.mode == .automatic) else { return }
        // T2 never asks. The write owns the keyboard from here: real keys typed while the field is observed and written, and until the tap
        // has seen the last key Strike posted, wait and arrive after it (I3, I-K).
        guard let finish = openWriteHold() else { return }
        guard tap.shadowEquals(typed.text) else { return finish() }
        let outcome = writer.writeKeyPlan(bundleID: typed.bundleID, pid: typed.pid, shadowText: typed.text, fixedText: fix.fixed,
                                          budget: LuskoWriterWriter.patience, readBack: true)
        guard case .sent(let after, _) = outcome else {
            if case .failed = outcome { writeFailed(bundleID: typed.bundleID) }
            if case .abortedMismatch = outcome, writer.lastObservation == .foreign { tap.resetShadow(.focusChanged) }
            return finish()
        }
        guard tap.replaceShadow(expected: typed.text, with: after) else { return finish() }
        tap.storeUndo(LuskoWriterUndoRecord(
            pid: typed.pid, bundleID: typed.bundleID, method: .keyPlan, before: typed.text, after: after,
            anchor: after.utf16.count, at: clock(),
            changedWords: fix.edits.filter { $0.kind.changesWords }.map(\.old),
            elementID: writer.focusedElementID(pid: typed.pid, budget: Self.elementBudget)))
        finish()
        noteFix(before: typed.text, line: fix.fixed, words: fix.edits.filter { $0.kind.changesWords }.map(\.old), bundleID: typed.bundleID)
        showTerminatorLines(for: fix.edits, settings: typed.settings, pid: typed.pid, bufferAfter: after)
        if typed.settings.hud {
            showHUD(title: LuskoWriterStrings.hudFixed(after, from: typed.text), detail: LuskoWriterStrings.hudRevertDetail,
                    seconds: typed.settings.noteSeconds)
        }
    }

    // MARK: Automatic: word boundaries (WPW-7, and its delta from spec 2)

    static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "LuskoWriterLatency")

    /// The word waits out the debounce, then waits again while keys are still arriving closer together than 35 ms, and is dropped
    /// (`holdRanOut`) when typing never settles. Waiting is a timer on the worker queue, never a sleep.
    func scheduleWord(_ typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState, after delay: TimeInterval) {
        queue.asyncAfter(max(0, delay)) { [weak self] in self?.wordStep(typed, state: state) }
    }

    func wordStep(_ typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState) {
        let now = clock()
        let timing = LuskoWriterAutoTiming.step(now: now, boundaryAt: typed.at, lastKeyAt: tap.keyActivity().lastAt)
        if let note = debugNote { note("wordStep \(timing) lastReset \(String(describing: tap.lastResetReason)) for \"\(typed.text)\"") }
        switch timing {
        case .wait(let seconds): scheduleWord(typed, state: state, after: seconds)
        case .abandon: skipWord(.holdRanOut, state: state)
        case .go: automaticWord(typed, state: state)
        }
    }

    /// The reason is logged by code and counted, never retried; the interval ends with it.
    func skipWord(_ reason: LuskoWriterAutoSkip, state: OSSignpostIntervalState?) {
        lock.withLock {
            autoStats.recordSkip(reason)
            skipLog.append((clock(), reason))
            if skipLog.count > 64 { skipLog.removeFirst() }
        }
        if let state { Self.signposter.endInterval("wordFix", state, "skip \(reason.rawValue)") }
        Self.log.debug("automatic word skipped: \(reason.rawValue, privacy: .public)")
        writeStatus()
    }

    /// A boundary key finished a word. A single guess or a forced correction is written at once; several guesses go to J1,
    /// only after 400 ms of idle, and the answer is written only if nothing moved while the model worked (G11) and the window
    /// in `LuskoWriterAutomatic.verdict` still allows it.
    func automaticWord(_ typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState) {
        let bundle = typed.bundleID
        let kind = LuskoWriterAutoGate.fieldKind(bundleID: bundle, popupOpen: popupProbe(typed.pid), secureInput: tap.secureInputProbe())
        var facts = LuskoWriterAutoFacts()
        facts.field = kind
        facts.keyboardBusy = tap.hold.isHolding
        facts.previousFixReadBack = !lock.withLock { lastFixFailed.remove(bundle) != nil }
        facts.typingSinceKnown = tap.currentLine().utf16.starts(with: typed.text.utf16)
        if let reason = LuskoWriterAutoGate.skipReason(facts) { return skipWord(reason, state: state) }

        // STEP 2: is the field still the one these keys went into? A new document can appear with no event at all, and the shadow then
        // holds another field's typing. The focused element is read at every boundary; a different one ends the session.
        var typed = typed
        let fieldLook = writer.observeField(pid: typed.pid)
        if fieldLook == nil, let note = debugNote { note("no field look") }
        if let look = fieldLook {
            let change = tap.reconcileSession(identity: look.identity, fieldTail: look.tail)
            if let note = debugNote { note("session \(change) tail \(look.tail.map { "\"\($0)\"" } ?? "nil") typed \"\(typed.text)\" now \"\(tap.currentLine())\"") }
            if case .newField = change {
                guard let line = LuskoWriterAutomatic.lineEnding(with: typed.text, in: tap.currentLine()),
                      LuskoWriterAutomatic.finishedWord(in: line) != nil else { return skipWord(.fieldChanged, state: state) }
                typed = LuskoWriterTapCore.Typed(text: line, bundleID: typed.bundleID, pid: typed.pid, mode: typed.mode, settings: typed.settings,
                                                 finishedSentence: typed.finishedSentence, wordFinished: typed.wordFinished, at: typed.at)
            }
        }

        let env = environment()
        let options = LuskoWriterFlowOptions.automaticWord(settings: typed.settings, env: env)
        lock.withLock { autoStats.recordWord() }
        switch LuskoWriterAutomatic.plan(line: typed.text, spell: spell, options: options) {
        case .nothing:
            Self.signposter.endInterval("wordFix", state, "no fix")
        case .skip(let reason):
            skipWord(reason, state: state)
        case .apply(let fix):
            lock.withLock { autoStats.recordAppliedWithoutModel() }
            commitWord(fix, typed: typed, state: state)
        case .ask(let ask):
            lock.withLock { autoStats.recordAsk() }
            guard env.engine != nil, LuskoWriterModelPolicy.allowsModel(
                sentenceWords: LuskoWriterModelPolicy.wordCountWithContext(in: ask.body), minimum: LuskoWriterModelPolicy.minSentenceWords) else {
                // No model is ready, or the sentence and what stands before it are under the minimum: rules only. A guess that
                // clearly beats the others is still written; otherwise the word is left alone.
                if let fix = LuskoWriterAutomatic.confidentFix(ask, options: options, spell: spell) {
                    lock.withLock { autoStats.recordAppliedWithoutModel() }
                    return commitWord(fix, typed: typed, state: state)
                }
                return skipWord(.modelNotReady, state: state)
            }
            scheduleModel(ask, typed: typed, state: state)
        }
    }

    /// J1 starts only once typing has been quiet for 400 ms after the boundary (spec 2.4), on its own queue so the key worker is
    /// never blocked by the engine.
    func scheduleModel(_ ask: LuskoWriterAutomatic.Ask, typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState,
                               after delay: TimeInterval = LuskoWriterAutoTiming.modelIdle) {
        modelQueue.asyncAfter(max(0, delay)) { [weak self] in
            guard let self else { return }
            let now = clock()
            switch LuskoWriterAutoTiming.modelStep(now: now, boundaryAt: typed.at, lastKeyAt: self.tap.keyActivity().lastAt) {
            case .wait(let seconds): self.scheduleModel(ask, typed: typed, state: state, after: seconds)
            case .abandon: self.skipWord(.holdRanOut, state: state)
            case .go: self.runModel(ask, typed: typed, state: state)
            }
        }
    }

    func runModel(_ ask: LuskoWriterAutomatic.Ask, typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState) {
        let env = environment()
        let options = LuskoWriterFlowOptions.automaticWord(settings: typed.settings, env: env)
        guard env.engine != nil else { return skipWord(.modelNotReady, state: state) }
        let outcome = LuskoWriterAutomatic.pickGuarded(ask, engine: env.engine, options: options, spell: spell,
                                                       snapshot: { [tap] in tap.staleSnapshot() })
        if outcome.modelCalled { lock.withLock { autoStats.recordModelCall() } }
        if let stale = outcome.skip { return skipWord(stale, state: state) }
        // The model gave no usable pick (not stale): a guess that clearly beats the others still settles the word.
        guard let fix = outcome.fix ?? LuskoWriterAutomatic.confidentFix(ask, options: options, spell: spell) else {
            return Self.signposter.endInterval("wordFix", state, "no pick")
        }
        queue.async { [weak self] in self?.commitWord(fix, typed: typed, state: state) }
    }

    /// Why a word write stopped before it began, from what the field said. None of these counts against the app.
    func skipReason(for observation: LuskoWriterObservation?, fix: LuskoWriterAutomatic.Fix) -> LuskoWriterAutoSkip {
        switch observation {
        case .hostRewrote(let hostWord)?:
            // The host (macOS autocorrect) changed the word first: if it made the word Strike was about to make, there is nothing to do.
            return LuskoWriterAX.hostFolded(hostWord) == LuskoWriterAX.hostFolded(fix.edit.new) ? .hostAlreadyFixed : .hostRewroteWord
        case .lagging?: return .fieldLagging
        case .selection?: return .cursorDidNotStep
        default: return .fieldWordMismatch
        }
    }

    /// The one write transaction of a word fix (STRIKE_INPUT_LAYER_REVIEW.md section 2.3): hold real keys, re-read the field, write with the
    /// field's own coordinates, read back, correct the shadow from the read-back, release the keys. A disagreement before the write is a
    /// benign skip; only a write that was made and failed counts against the app.
    func commitWord(_ fix: LuskoWriterAutomatic.Fix, typed: LuskoWriterTapCore.Typed, state: OSSignpostIntervalState) {
        guard let finish = openWriteHold() else { return skipWord(.anotherFixOwnsKeyboard, state: state) }
        // From here real keys wait, so what the shadow holds is final: any text typed after the word is what the keys already said.
        let current = tap.currentLine()
        let fixedNow: String
        let method: LuskoWriterUndoRecord.Method
        let outcome: LuskoWriterWriteOutcome
        switch LuskoWriterAutomatic.verdict(storedLine: fix.storedLine, current: current) {
        case .skip(let why):
            finish()
            return skipWord(LuskoWriterAutoGate.reason(forVerdict: why), state: state)
        case .keyPlan:
            // Nothing typed since the word: the key plan reaches the word and the boundary after it, counted from the observed field.
            fixedNow = fix.fixedLine
            method = .keyPlan
            outcome = writer.writeKeyPlan(bundleID: typed.bundleID, pid: typed.pid, shadowText: fix.storedLine, fixedText: fixedNow,
                                          budget: LuskoWriterWriter.patience, readBack: true)
        case .axRange:
            // Newer text exists: replace the word where it sits, by AX range only. No key is posted, so the letters the person
            // typed ahead are never touched and always survive (A2).
            fixedNow = LuskoWriterAlignment.apply([fix.edit], to: current)
            method = .axRange
            outcome = writer.writeWordByRange(bundleID: typed.bundleID, pid: typed.pid, shadowText: current, wordRange: fix.word.range,
                                              replacement: fix.edit.new, fixedText: fixedNow, budget: LuskoWriterWriter.patience)
        }
        guard case .sent(let after, _) = outcome else {
            finish()
            switch outcome {
            case .abortedMismatch:
                let observation = writer.lastObservation
                if case .hostRewrote(let hostWord)? = observation {
                    // I5 for a host rewrite: the shadow follows what the host made of the word.
                    let units = Array(current.utf16)
                    let range = fix.word.range
                    if range.upperBound <= units.count {
                        let followed = String(decoding: units[0..<range.lowerBound], as: UTF16.self) + hostWord
                            + String(decoding: units[range.upperBound...], as: UTF16.self)
                        _ = tap.replaceShadow(expected: current, with: followed)
                    }
                } else if observation == .foreign {
                    tap.resetShadow(.focusChanged)
                }
                return skipWord(skipReason(for: observation, fix: fix), state: state)
            case .failed:
                writeFailed(bundleID: typed.bundleID)
                return skipWord(.fieldDidNotReadBack, state: state)
            default:
                return skipWord(.holdRanOut, state: state)
            }
        }
        // The replacement is on screen and read back. A1's clock stops here; the cue and the bookkeeping below come after it.
        let seconds = clock() - typed.at
        Self.signposter.endInterval("wordFix", state, "fixed")
        lock.withLock { latency.record(seconds: seconds) }
        guard tap.replaceShadow(expected: current, with: after) else { finish(); return writeStatus() }
        tap.storeUndo(LuskoWriterUndoRecord(
            pid: typed.pid, bundleID: typed.bundleID, method: method, before: current, after: after,
            anchor: after.utf16.count, at: clock(), changedWords: [fix.edit.old],
            elementID: writer.focusedElementID(pid: typed.pid, budget: Self.elementBudget)))
        finish()
        noteFix(before: current, line: fixedNow, words: [fix.edit.old], bundleID: typed.bundleID)
        if typed.settings.hud {
            showHUD(title: LuskoWriterStrings.hudFixed(after, from: current), detail: LuskoWriterStrings.hudRevertDetail,
                    seconds: typed.settings.noteSeconds)
        }
        if LuskoWriterStrikeLine.showsLine(for: fix.edit.kind) {
            showWordLine(settings: typed.settings, pid: typed.pid, bufferAfter: after, start: fix.word.range.lowerBound,
                         length: fix.edit.new.utf16.count, text: fix.edit.new)
        }
        writeStatus()
    }

    func scheduleT3(_ typed: LuskoWriterTapCore.Typed) {
        let generation = lock.withLock { () -> Int in
            t3Generation += 1
            return t3Generation
        }
        t3Queue.asyncAfter(typed.settings.t3Pause) { [weak self] in
            guard let self, self.lock.withLock({ self.t3Generation == generation }) else { return }
            self.prepare(typed)
        }
    }

    /// T3: nothing is written. The full pipeline runs for the exact line and its result waits in the cache.
    func prepare(_ typed: LuskoWriterTapCore.Typed) {
        guard tap.shadowEquals(typed.text), LuskoWriterPauseTrigger.shouldPrepare(shadowText: typed.text) else { return }
        let env = environment()
        // Without the engine the Return path already does everything T3 could, in under 30 ms.
        guard env.engineReady else { return }
        let options = LuskoWriterFlowOptions.speculative(settings: typed.settings, env: env)
        let result = LuskoWriterPipeline.run(typed.text, options: options, spell: spell, engine: env.engine)
        guard tap.shadowEquals(typed.text) else { return }
        lock.withLock { cache.store(result, for: typed.text, dialect: typed.settings.dialect) }
    }

    // MARK: Cmd-Z and the panel's Undo

    /// The AX question asked when a fix is recorded and again before it is reverted: small, because it sits on the hold.
    static let elementBudget: TimeInterval = 0.03
    static let revertElementBudget: TimeInterval = 0.05

    /// Adds the identity of the focused element to a record (nil when AX cannot say; the record then imposes nothing).
    func withElement(_ record: LuskoWriterUndoRecord) -> LuskoWriterUndoRecord {
        var copy = record
        copy.elementID = writer.focusedElementID(pid: record.pid, budget: Self.elementBudget)
        return copy
    }

    /// Cmd-Z: the tap swallowed it and took the record. If the revert cannot be done safely, the Cmd-Z goes back to the app.
    func revert(_ record: LuskoWriterUndoRecord) {
        queue.async { [self] in
            if !performRevert(record) {
                // The revert could not be done safely (the field changed, AX disagreed, another field has focus): the
                // Cmd-Z was Strike's to take, so it is handed back to the app rather than lost.
                tap.openSelfPostWindow()
                tap.replayer.post(keyCode: LuskoWriterKeyCode.z, flags: CGEventFlags.maskCommand.rawValue)
            }
        }
    }

    /// WPW-8: the panel's Undo. Same record, same rules (no key or click since, same app in front), longer window. The
    /// answer says whether anything was reverted; on a refusal nothing was typed and nothing is handed back.
    func undoFromPanel(completion: @escaping (Bool) -> Void) {
        guard let record = tap.takePanelUndo() else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        queue.async { [self] in
            let done = performRevert(record)
            DispatchQueue.main.async { completion(done) }
        }
    }

    /// The shared revert: the field must still be the element the fix was made in, then the inverse key plan (verified
    /// against AX where AX exists). On success the HUD says so, the panel's last fix is cleared and a word reverted for the
    /// second time is offered for the dictionary.
    func performRevert(_ record: LuskoWriterUndoRecord) -> Bool {
        // RW3: a sentence rewrite's undo counts toward its suppression (three undos stop that sentence being rewritten again).
        if let key = record.sentenceKey { rewriteSuppression.recordUndo(key) }
        let current = record.elementID == nil ? nil : writer.focusedElementID(pid: record.pid, budget: Self.revertElementBudget)
        guard LuskoWriterUndoBook.elementMatches(record: record.elementID, current: current) else { return false }
        if let span = record.span { return revertSpan(record, span: span) }
        guard let finish = openWriteHold() else { return false }
        let outcome = writer.writeKeyPlan(bundleID: record.bundleID, pid: record.pid, shadowText: record.after,
                                          fixedText: record.before, budget: LuskoWriterDeadline.manual, readBack: true)
        guard case .sent(let restored, _) = outcome else {
            if case .failed = outcome { writeFailed(bundleID: record.bundleID) }
            finish()
            return false
        }
        _ = tap.replaceShadow(expected: record.after, with: restored)
        finish()
        showHUD(title: LuskoWriterStrings.hudUndone, detail: LuskoWriterStrings.hudUndoneDetail,
                seconds: Self.hudFlashSeconds)
        tap.mainAsync { [weak self] in self?.onLastFix?(nil) }
        showUndoLine(record)
        offerDictionary(after: record)
        return true
    }

    func offerDictionary(after record: LuskoWriterUndoRecord) {
        let after = tap.ignoredWords
        let before = lock.withLock { () -> Set<String> in
            let old = knownIgnored
            knownIgnored = after
            return old
        }
        // The third revert of a word's fix: from now on Strike leaves that word alone, across restarts (spec 2.5).
        for word in record.changedWords where after.contains(word.lowercased()) && !before.contains(word.lowercased()) {
            dictionary.suppress(word)
        }
        guard let word = LuskoWriterDictionaryOffer.word(changedWords: record.changedWords, ignoredBefore: before,
                                                         ignoredAfter: after, dictionary: dictionary.snapshot) else { return }
        tap.mainAsync { [weak self] in self?.onDictionaryOffer?(word) }
    }

    /// Tells the panel what the last fix was. The line stays in memory only and is cleared on pause, lock and quit.
    func noteFix(before: String, line: String, words: [String], bundleID: String, rewrite: Bool = false) {
        let fix = LuskoWriterLastFix(before: before, line: line, changedWords: words, bundleID: bundleID, isRewrite: rewrite)
        tap.mainAsync { [weak self] in self?.onLastFix?(fix) }
    }

}
