// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2, §5.5, §5.6). APP-ONLY. The screen half of Sentence-end/Automatic mode. The flow itself
// (T1/T2/T3, the word step, Cmd-Z) is `LuskoWriterFlowCore` (test-linked); this subclass adds the HUD, the red lines, the offers, the RW3
// rewrite lane and the status file. Original description of the whole: the glue between
// the tap (which swallows and replays), the pure planner (which decides), the AX-verified writer (which types), the
// undo book and the HUD.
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
// Everything here runs OFF the main thread (the tap thread only schedules). Spell checking hops to main per call because
// NSSpellChecker is a main-thread API; the engine (a unix socket) does not. Only counts and timings are written to disk.

import AppKit
import Carbon.HIToolbox
import os

/// NSSpellChecker is main-thread; the flow's workers are not. Per-call hop, no hop when already on main.
final class LuskoWriterMainThreadSpellChecker: LuskoWriterSpellChecking {
    private var inner: LuskoWriterSystemSpellChecker?

    private func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    private func checker() -> LuskoWriterSystemSpellChecker {
        if let inner { return inner }
        let made = LuskoWriterSystemSpellChecker()
        inner = made
        return made
    }

    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
        onMain { checker().misspelledRanges(in: text, dialect: dialect) }
    }

    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
        onMain { checker().guesses(forRange: range, in: text, dialect: dialect) }
    }

    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool {
        onMain { checker().isCorrect(word, dialect: dialect) }
    }
}

extension LuskoWriterEngineProcess: LuskoWriterEngineProcessing {}

final class LuskoWriterFlow: LuskoWriterFlowCore {
    /// Set by the service: the helper's pid and the number of orphans reaped (for `writer status`).
    /// `helperOverride`: the helper is not the bundled one (a developer-build override, e.g. the test-only stub): reported so no result can
    /// pass it off as the model. `breakerOpen`/`breakerTrips`: the engine circuit breaker.
    /// Per-app accessibility opt-in: apps switched on right now, and apps that do not have the attribute.
    var axOptInInfo: () -> (active: Int, unsupported: [String]) = { (0, []) }
    var engineInfo: () -> (pid: Int32?, orphansReaped: Int, helperOverride: Bool, breakerOpen: Bool, breakerTrips: Int) = { (nil, 0, false, false, 0) }
    private let strikeQueue = DispatchQueue(label: "cloud.noet.lusko.writer.strike", qos: .userInitiated)
    private let statusQueue = DispatchQueue(label: "cloud.noet.lusko.writer.flow.status", qos: .utility)

    // Main thread only.
    private var hud: LuskoWriterHUD?
    private var strikeOverlay: LuskoWriterStrikeLineOverlay?

    init(tap: LuskoWriterTap, writer: LuskoWriterWriter, dictionary: LuskoWriterDictionaryStore, statusURL: URL?) {
        super.init(tap: tap, writer: writer, dictionary: dictionary, statusURL: statusURL, spell: LuskoWriterMainThreadSpellChecker())
        popupProbe = { LuskoWriterSystemPopupProbe.popupOpen(frontPID: $0) }
        onReviewOffer = { [weak self] offer, settings, fieldStart in self?.reviewOffered(offer, settings: settings, fieldStart: fieldStart) }
        tap.offerPending = { [weak self] in self?.offers.isPending ?? false }
        tap.onOfferAccept = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.acceptOffer() } } }
    }

    /// L2 v2: a large model change is offered (the same pill and accept key as a sentence rewrite), never applied behind the writer's back.
    private func reviewOffered(_ offer: LuskoWriterPendingOffer, settings: LuskoWriterSettings, fieldStart: Int) {
        if let block = offerBlock(bundleID: offer.bundleID, pid: offer.pid) {
            offers.noteSkip(block)
            reviewOfferEnded(key: offer.key, kind: nil)
            return skipReview(.reviewOffered)
        }
        if let code = offers.present(offer, lifetime: settings.waitingSeconds) {
            reviewOfferEnded(key: offer.key, kind: nil)
            offers.noteSkip(code)
            return skipReview(.reviewOffered)
        }
        writeStatus()
        strikeQueue.async { [weak self, writer] in
            var rect: CGRect?, start: CGRect?
            let words = LuskoWriterText.words(in: offer.original)
            func wordRect(_ word: LuskoWriterWord) -> CGRect? {
                let range = NSRange(location: fieldStart + word.range.lowerBound, length: word.range.count)
                return writer.changedWordRect(pid: offer.pid, range: range, text: word.text, budget: LuskoWriterStrikeLine.reviewBudgetSeconds,
                                              allowUnread: writer.keyWriteApp(offer.bundleID))
            }
            if let last = words.last { rect = wordRect(last) }
            // The pill starts under the sentence's first word (design section 3.1).
            if let first = words.first, words.count > 1 { start = wordRect(first) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.offerController().show(offer, axRect: rect, startAX: start, settings: settings)
                }
            }
        }
    }

    func attach() {
        // The first spelling question of a session loads the dictionaries (tens of milliseconds): ask it now, off the main
        // thread, so the first Return hold does not pay for it.
        let dialect = LuskoWriterSettings().dialect
        DispatchQueue.global(qos: .utility).async { [spell] in _ = spell.isCorrect("warm", dialect: dialect) }
        // RW3: build the rewrite lane here, on the main thread, so the lazy property is never first touched from the tap thread.
        _ = rewriteLane
        attachCore()
    }

    override func attachScreen() {
        // Return, an arrow, Home/End/Page and a mouse down clear any red line still on screen (design section 1.5).
        tap.onCancelLines = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.strikeOverlay?.cancelAll() } } }
    }

    override func didType(_ typed: LuskoWriterTap.Typed) {
        offerTyped()
        // RW3: the automatic sentence rewrite restarts its idle timer on every buffered key (Automatic and Sentence-end only).
        if typed.mode == .automatic || typed.mode == .sentenceEnd { rewriteLane.typed(typed) }
    }

    // MARK: RW3: the automatic sentence rewrite (lane in `LuskoWriterRewriteLane`)

    private lazy var rewriteJob = LuskoWriterRewriteJob(tap: tap, writer: writer, suppression: rewriteSuppression)

    private lazy var rewriteLane: LuskoWriterRewriteLane = {
        let lane = LuskoWriterRewriteLane(tap: tap, job: rewriteJob, hooks: LuskoWriterRewriteLane.Hooks(
            engine: { [weak self] in self?.readyEngine() },
            profile: { [weak self] bundleID in self?.rewriteProfile(for: bundleID) },
            autoApply: { profile in LuskoWriterStrikeSentence.autoApplies(profile, setting: LuskoWriterSettings.load().rewriteAutoApply[profile.id]) },
            offerBlock: { [weak self] bundleID, pid in self?.offerBlock(bundleID: bundleID, pid: pid) },
            dictionaryWords: { [weak self] in Set(self?.dictionary.snapshot.words ?? []) },
            reviewDue: { [weak self] in self?.reviewIsDue ?? false }))
        lane.onApplied = { [weak self] applied in self?.rewriteApplied(applied) }
        lane.onSkip = { [weak self] code in self?.rewriteSkipped(code) }
        lane.onOffered = { [weak self] offer, settings in self?.rewriteOffered(offer, settings: settings) }
        return lane
    }()

    // MARK: decision 9: larger changes ask first

    /// The pending offer and its memory (no re-offer, per-app suppression, counts). Shared with the rewrite job.
    var offers: LuskoWriterOfferBook { rewriteJob.offers }

    /// The offer's screen side. Created and used on the main thread only.
    private var offerUI: LuskoWriterOfferController?

    /// Excluded app, secure field or an IME composition: no offer. Runs on the lane's queue.
    private func offerBlock(bundleID: String, pid: pid_t) -> String? {
        let settings = LuskoWriterSettings.load()
        return LuskoWriterOfferGate.block(excluded: LuskoWriterAppRules.isExcluded(bundleID, userRules: settings.userRules),
                                          secureInput: tap.secureInputProbe(),
                                          composing: writer.isComposing(pid: pid, budget: 0.03))
    }

    /// An offer was stored: put the pill under the sentence. The sentence's end rect comes from AX on the strike queue first.
    private func rewriteOffered(_ offer: LuskoWriterPendingOffer, settings: LuskoWriterSettings) {
        writeStatus()
        let glyphs = LuskoWriterWriterGlyphs(writer: writer, pid: offer.pid, text: offer.line)
        strikeQueue.async { [weak self] in
            let last = offer.range.upperBound - 1
            let rect = last >= offer.range.lowerBound ? glyphs.glyphRect(atUTF16: last) : nil
            let start = last > offer.range.lowerBound ? glyphs.glyphRect(atUTF16: offer.range.lowerBound) : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let controller = self.offerController()
                    controller.show(offer, axRect: rect, startAX: start, settings: settings)
                }
            }
        }
    }

    @MainActor
    private func offerController() -> LuskoWriterOfferController {
        if let offerUI { return offerUI }
        let controller = LuskoWriterOfferController(book: offers)
        controller.apply = { [weak self] offer in self?.queue.async { self?.applyOffer(offer) } }
        controller.onChange = { [weak self] in self?.writeStatus() }
        controller.onDismissed = { [weak self] offer, kind in self?.reviewOfferEnded(key: offer.key, kind: kind) }
        offerUI = controller
        return controller
    }

    /// The accept key was pressed (main thread).
    @MainActor
    func acceptOffer() { offerController().accept() }

    /// Any keystroke the tap buffered ends a pending offer silently (the typing case). Cheap when nothing is pending.
    private func offerTyped() {
        guard offers.isPending else { return }
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.offerUI?.dismiss(.typed) } }
    }

    /// The verified write of an accepted offer: one undo record for the sentence, then the sentence-wide red line.
    private func applyOffer(_ offer: LuskoWriterPendingOffer) {
        if offer.profileID == Self.reviewOfferProfile {
            _ = applyReviewOffer(offer)
            return
        }
        switch rewriteJob.apply(offer) {
        case .landed(let line, let sentence, let before, let after):
            let settings = LuskoWriterSettings.load()
            rewriteApplied(LuskoWriterRewriteLane.Applied(bundleID: offer.bundleID, pid: offer.pid, bufferAfter: line,
                                                          sentenceAfter: sentence, sentenceBefore: before, sentenceAfterText: after,
                                                          settings: settings))
        case .skipped(let code):
            offers.noteSkip(code)
            rewriteSkipped(code)
        case .offered, .silent:
            break
        }
    }

    /// `writer status`: offers shown, accepted, dismissed, and the code of the last offer that was not made. Counts and codes only.
    var offerCounters: (shown: Int, accepted: Int, dismissed: Int, lastSkip: String?) { offers.counters }

    /// The engine only when it is ready (one model, one slot; not ready means rules only).
    private func readyEngine() -> LuskoWriterCompleting? {
        let engine = lock.withLock { self.engine }
        return (engine?.isReady ?? false) ? engine : nil
    }

    /// The profile for an app: the stored profiles (Improve is seeded on first use) through the per-app bindings, which sit beside
    /// the profile folder so an export never carries them. Nil when the writer folder is unknown.
    private func rewriteProfile(for bundleID: String) -> LuskoWriterProfile? {
        guard let writerDirectory = statusURL?.deletingLastPathComponent() else { return nil }
        return LuskoWriterProfileResolution.resolve(forApp: bundleID, in: writerDirectory)
    }

    private func rewriteApplied(_ applied: LuskoWriterRewriteLane.Applied) {
        lock.withLock { autoStats.recordRewriteApplied() }
        writeStatus()
        noteFix(before: applied.sentenceBefore, line: applied.sentenceAfterText, words: [], bundleID: applied.bundleID, rewrite: true)
        if applied.settings.hud {
            showHUD(title: LuskoWriterStrings.hudFixed(applied.sentenceAfterText, from: applied.sentenceBefore), detail: LuskoWriterStrings.hudRevertDetail,
                    seconds: applied.settings.noteSeconds)
        }
        showSentenceLine(settings: applied.settings, pid: applied.pid, bufferAfter: applied.bufferAfter,
                         range: applied.sentenceAfter, text: applied.sentenceAfterText)
    }

    /// RW3: the rewrite counts for `writer status`. Counts and codes only.
    var rewriteCounters: (applied: Int, skips: [String: Int], lastSkip: String?) {
        lock.withLock { (autoStats.rewritesApplied, autoStats.rewriteSkips, autoStats.lastRewriteSkip) }
    }

    private func rewriteSkipped(_ code: String) {
        lock.withLock { autoStats.recordRewriteSkip(code) }
        writeStatus()
    }

    /// The red line over a rewritten SENTENCE (decision 5): one segment per visual line, first letter to last, swept in reading
    /// order. Glyph rects come from AX one unit at a time, on the strike queue, after the write has landed. No rects, no line.
    private func showSentenceLine(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, range: Range<Int>, text: String) {
        guard LuskoWriterStrikeLine.isEnabled(settings) else { return }
        let glyphs = LuskoWriterWriterGlyphs(writer: writer, pid: pid, text: bufferAfter)
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        strikeQueue.async { [weak self] in
            guard let segments = LuskoWriterStrikeSentence.segments(text: bufferAfter, range: range, glyphs: glyphs) else { return }
            let shares = LuskoWriterStrikeSentence.sweepShares(segments, words: words)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                    var delay: TimeInterval = 0
                    for (segment, share) in zip(segments, shares) {
                        var tuning = settings.lineTuning
                        tuning.sweep = share
                        let rect = CGRect(x: segment.minX, y: segment.rect.minY, width: max(1, segment.maxX - segment.minX),
                                          height: segment.rect.height)
                        self.strikeOverlay?.show(axRect: rect, kind: .fix, text: text, mark: .word, delay: delay, tuning: tuning)
                        delay += share
                    }
                }
            }
        }
    }
    /// The thin red line over changed text (spec 9, and the designer's tokens in `LuskoWriterStrikeLine`), behind its own switch.
    /// Asked after the write, off the key worker, and only while the rect can still be read within the start budget (50 ms): a late
    /// line on a word the person has typed past is noise. An app that reports no bounds gets no line. `start` and `length` are the
    /// changed text's UTF-16 place in `bufferAfter`, the buffer that ends at the caret.
    private func showLine(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, start: Int, length: Int, text: String,
                          kind: LuskoWriterStrikeLine.Kind, mark: LuskoWriterStrikeLineOverlay.Mark, delay: TimeInterval = 0) {
        guard LuskoWriterStrikeLine.isEnabled(settings), length > 0 else { return }
        let issued = ProcessInfo.processInfo.systemUptime
        let count = bufferAfter.utf16.count
        // The text the line goes over, exactly as it sits in the buffer (the field must hold this there, or there is no line).
        let utf16 = Array(bufferAfter.utf16)
        guard start >= 0, start + length <= utf16.count else { return }
        let placed = String(decoding: utf16[start..<(start + length)], as: UTF16.self)
        strikeQueue.async { [weak self, writer] in
            guard let rect = writer.wordBounds(pid: pid, bufferUTF16Count: count, wordStart: start, newWord: placed,
                                               budget: LuskoWriterStrikeLine.startBudgetSeconds),
                  LuskoWriterStrikeLine.sane(rect),
                  ProcessInfo.processInfo.systemUptime - issued <= LuskoWriterStrikeLine.startBudgetSeconds * 2 else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                    self.strikeOverlay?.show(axRect: rect, kind: kind, text: text, mark: mark, delay: delay, tuning: settings.lineTuning)
                }
            }
        }
    }

    /// The Appearance section's Preview: plays the line with the current settings over a sample word at the pointer, so the person can
    /// tune by looking. No text is read or written.
    @MainActor
    func previewStrikeLine(slowMotion: Bool = false) {
        guard let primary = NSScreen.screens.first else { return }
        let mouse = NSEvent.mouseLocation
        // A word-sized rect, in Accessibility's space (top-left origin), a little above the pointer.
        let rect = CGRect(x: mouse.x - 30, y: primary.frame.height - mouse.y - 40, width: 60, height: 16)
        if strikeOverlay == nil { strikeOverlay = LuskoWriterStrikeLineOverlay() }
        strikeOverlay?.show(axRect: rect, kind: .fix, text: "Strike", mark: .word,
                            tuning: LuskoWriterStrikeLine.previewTuning(LuskoWriterSettings.load().lineTuning, slowMotion: slowMotion))
    }

    /// T2 wrote edits to a finished sentence: a line over each changed word, a comma and the end mark (a capital alone gets none).
    /// Every request is measured on its own: a word the field cannot place loses its line and leaves the others alone.
    override func showLineRequests(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, requests: [LuskoWriterStrikeLine.LineRequest]) {
        guard LuskoWriterStrikeLine.isEnabled(settings) else { return }
        let count = bufferAfter.utf16.count
        let utf16 = Array(bufferAfter.utf16)
        let issued = ProcessInfo.processInfo.systemUptime
        strikeQueue.async { [weak self, writer] in
            var began = issued
            for request in requests where request.range.count > 0 {
                defer { began = ProcessInfo.processInfo.systemUptime }
                guard request.range.lowerBound >= 0, request.range.upperBound <= utf16.count else { continue }
                // The text the line goes over, exactly as it sits in the buffer (the field must hold this there, or there is no line).
                let placed = String(decoding: utf16[request.range], as: UTF16.self)
                // Each line is fresh for its own turn: one that waited behind the words before it is not stale for that.
                guard let rect = writer.wordBounds(pid: pid, bufferUTF16Count: count, wordStart: request.range.lowerBound, newWord: placed,
                                                   budget: LuskoWriterStrikeLine.startBudgetSeconds),
                      LuskoWriterStrikeLine.sane(rect),
                      ProcessInfo.processInfo.systemUptime - began <= LuskoWriterStrikeLine.startBudgetSeconds * 2 else { continue }
                let mark: LuskoWriterStrikeLineOverlay.Mark = request.kind == .endMark ? .endMark : (request.kind == .comma ? .comma : .word)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                        self.strikeOverlay?.show(axRect: rect, kind: .fix, text: request.text, mark: mark, delay: request.delay,
                                                 tuning: settings.lineTuning, maxLines: requests.count)
                    }
                }
            }
        }
    }

    /// Cmd-Z or the panel's Undo restored the typed text: a neutral grey line retracts over the restored word.
    override func showUndoLine(_ record: LuskoWriterUndoRecord) {
        let settings = LuskoWriterSettings.load()
        guard let edit = (LuskoWriterAlignment.edits(from: record.after, to: record.before) ?? []).first(where: { !$0.new.isEmpty }) else { return }
        showLine(settings: settings, pid: record.pid, bufferAfter: record.before, start: edit.range.lowerBound, length: edit.new.utf16.count,
                 text: edit.new, kind: .undo, mark: .word)
    }
    /// SENTENCE REVIEW: the line over each changed word, asked of Accessibility by the word's place in the field. A late line on text the person
    /// has typed past is noise, and a word whose place cannot be confirmed gets none.
    override func showReviewLines(settings: LuskoWriterSettings, pid: Int32, spans: [LuskoWriterSentenceReview.LineSpan]) {
        super.showReviewLines(settings: settings, pid: pid, spans: spans)
        guard LuskoWriterStrikeLine.isEnabled(settings) else { return }
        let unread = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier.map { writer.keyWriteApp($0) } ?? false
        strikeQueue.async { [weak self, writer] in
            // A Chromium app's word geometry follows its accessibility switch by 1.4-4.4 s: there the field is asked again, every 0.3 s, for up
            // to 4.5 s (each answer validated and re-checked against the text); a line appears only once the place is real.
            let giveUp = Date().addingTimeInterval(unread ? Self.chromiumGeometryWait : 0)
            var rects = [(CGRect, String)]()
            var pending = spans
            repeat {
                pending = pending.filter { span in
                    guard let rect = writer.changedWordRect(pid: pid, range: span.range, text: span.text,
                                                            budget: LuskoWriterStrikeLine.reviewBudgetSeconds, allowUnread: unread) else { return true }
                    rects.append((rect, span.text))
                    return false
                }
                if pending.isEmpty || Date() >= giveUp { break }
                Thread.sleep(forTimeInterval: 0.3)
            } while true
            guard !rects.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                    for (rect, text) in rects {
                        self.strikeOverlay?.show(axRect: rect, kind: .fix, text: text, mark: .word, delay: 0, tuning: settings.lineTuning, maxLines: rects.count)
                    }
                }
            }
        }
    }

    static let chromiumGeometryWait: TimeInterval = 4.5

    /// CHROMIUM: lines measured (and validated) by the review while it held input; drawn as given.
    override func showReviewLineRects(settings: LuskoWriterSettings, rects: [(rect: CGRect, text: String)]) {
        super.showReviewLineRects(settings: settings, rects: rects)
        guard LuskoWriterStrikeLine.isEnabled(settings), !rects.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                for (rect, text) in rects {
                    self.strikeOverlay?.show(axRect: rect, kind: .fix, text: text, mark: .word, delay: 0, tuning: settings.lineTuning, maxLines: rects.count)
                }
            }
        }
    }

    /// An accepted offer: one line under the whole sentence, from its first word's first letter to its last word's last letter. When the two
    /// words are on different visual lines nothing is drawn (never a line across the wrong place).
    override func showReviewSentenceLine(settings: LuskoWriterSettings, pid: Int32, fieldStart: Int, text: String) {
        guard LuskoWriterStrikeLine.isEnabled(settings) else { return }
        let words = LuskoWriterText.words(in: text)
        guard let first = words.first, let last = words.last else { return }
        let unread = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier.map { writer.keyWriteApp($0) } ?? false
        strikeQueue.async { [weak self, writer] in
            func rect(_ word: LuskoWriterWord) -> CGRect? {
                writer.changedWordRect(pid: pid, range: NSRange(location: fieldStart + word.range.lowerBound, length: word.range.count),
                                       text: word.text, budget: LuskoWriterStrikeLine.reviewBudgetSeconds, allowUnread: unread)
            }
            guard let a = rect(first), let b = rect(last), abs(a.minY - b.minY) < max(a.height, b.height) / 2, b.maxX > a.minX else { return }
            let whole = CGRect(x: a.minX, y: min(a.minY, b.minY), width: b.maxX - a.minX, height: max(a.height, b.height))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.strikeOverlay == nil { self.strikeOverlay = LuskoWriterStrikeLineOverlay() }
                    self.strikeOverlay?.show(axRect: whole, kind: .fix, text: text, mark: .word, delay: 0, tuning: settings.lineTuning)
                }
            }
        }
    }

    override func showWordLine(settings: LuskoWriterSettings, pid: Int32, bufferAfter: String, start: Int, length: Int, text: String) {
        showLine(settings: settings, pid: pid, bufferAfter: bufferAfter, start: start, length: length, text: text, kind: .fix, mark: .word)
    }

    // MARK: HUD (main thread)

    override func showHUD(title: String, detail: String, seconds: TimeInterval) {
        super.showHUD(title: title, detail: detail, seconds: seconds)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.hud == nil { self.hud = LuskoWriterHUD() }
                self.hud?.show(title: title, detail: detail, seconds: seconds)
            }
        }
    }

    override func hideHUD() {
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.hud?.hide() } }
    }
    // MARK: status (timings and counts only, never text)

    private struct Snapshot: Codable {
        var holds: Int
        var fixesWritten: Int
        var passedAfterHold: Int
        var watchdogReleases: Int
        var askHolds: Int
        var writeFailures: Int
        var engineSamples: Int
        var rulesSamples: Int
        var engineP95Ms: Double?
        var rulesP95Ms: Double?
        /// I-L: engineP95Ms / rulesP95Ms are STRIKE'S OWN time (Return swallowed to Return posted). The app's catch-up after
        /// that is `catchUpP95Ms`: reported, not gated.
        var catchUpSamples: Int
        var catchUpP95Ms: Double?
        /// The whole hold, app waits included, so the split above hides nothing.
        var totalP95Ms: Double?
        // WPW-7 delta: Automatic's counters (A4) and the boundary-to-fix latency window (A1).
        var autoWords: Int
        var autoAppliedWithoutModel: Int
        var autoAsks: Int
        var autoModelCalls: Int
        var autoModelCallRate: Double
        var autoStaleDrops: Int
        var autoSkips: [String: Int]
        /// RW3: sentence rewrites that landed, and the rewrites that did not, by code (counts only). `lastRewriteSkip` is the code.
        var autoRewrites: Int
        var autoRewriteSkips: [String: Int]
        /// SENTENCE REVIEW: reviews that read a sentence, that were written, whose model answer a guard refused, and that shipped the rules
        /// result only (counts, never text).
        var autoReviews: Int
        var autoReviewsLanded: Int
        var autoReviewsRefused: Int
        var autoReviewsRulesOnly: Int
        var automaticMode: String
        /// macOS's own "Correct spelling automatically" is on (Strike coexists: it leaves a word the host already fixed).
        var hostAutocorrect: Bool
        /// The model helper's pid (nil when stopped) and the orphaned helpers ended at launch.
        var helperPid: Int32?
        var orphansReaped: Int
        /// SENTENCE REVIEW: why nothing was written, by code (counts only, never text): skips, model answers a guard refused, and large
        /// changes shown as offers. `lastReviewSkip` is the most recent code.
        var axOptInActive: Int
        var axOptInUnsupported: [String]
        var reviewSkips: [String: Int]
        var reviewRefusals: [String: Int]
        var reviewsOffered: Int
        var lastReviewSkip: String?
        var helperOverride: Bool
        var breakerOpen: Bool
        var breakerTrips: Int
        var lastRewriteSkip: String?
        var latencySamples: Int
        var latencyP50Ms: Double?
        var latencyP95Ms: Double?
        /// Track 0: the build these counters belong to (the counters are in memory, so each launch of a build starts them at zero), the
        /// median milliseconds per phase of recent landed reviews, the last review's phases, stale reviews split by cause, and landed and
        /// skipped reviews per app. Bundle IDs, counts and timings only, never text.
        var buildEpoch: String
        var phaseSamples: Int
        var phaseP50Ms: [String: Double]
        var lastReviewPhasesMs: [String: Double]?
        var reviewStaleTyping: Int
        var reviewStaleText: Int
        var reviewsCarried: Int
        var reviewCacheHits: Int
        var appReviews: [String: LuskoWriterAutoStats.AppReviews]
        var updatedAt: TimeInterval
    }

    /// The running build's number (CFBundleVersion) and marketing version: counters from different builds are not comparable.
    static let buildEpoch: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?")+\(info?["CFBundleVersion"] as? String ?? "?")"
    }()

    override func writeStatus() {
        guard let statusURL else { return }
        let (stats, auto, latency, phaseWindow, lastPhases) = lock.withLock { (self.stats, self.autoStats, self.latency, self.phaseWindow, self.lastReviewPhases) }
        let epoch = Self.buildEpoch
        let mode = tap.reviewContext().settings.automaticMode
        let hostAutocorrect = LuskoWriterHostTyping.current().autocorrect
        let info = engineInfo()
        let axInfo = axOptInInfo()
        statusQueue.async {
            let snapshot = Snapshot(
                holds: stats.holds, fixesWritten: stats.fixesWritten, passedAfterHold: stats.passedAfterHold,
                watchdogReleases: stats.watchdogReleases, askHolds: stats.askHolds, writeFailures: stats.writeFailures,
                engineSamples: stats.engineMillis.count, rulesSamples: stats.rulesMillis.count,
                engineP95Ms: stats.engineP95, rulesP95Ms: stats.rulesP95,
                catchUpSamples: stats.catchUpMillis.count, catchUpP95Ms: stats.catchUpP95, totalP95Ms: stats.totalP95,
                autoWords: auto.words, autoAppliedWithoutModel: auto.appliedWithoutModel, autoAsks: auto.asks,
                autoModelCalls: auto.modelCalls, autoModelCallRate: auto.modelCallRate, autoStaleDrops: auto.staleDrops,
                autoSkips: auto.skips, autoRewrites: auto.rewritesApplied, autoRewriteSkips: auto.rewriteSkips,
                autoReviews: auto.reviews, autoReviewsLanded: auto.reviewsLanded, autoReviewsRefused: auto.reviewsRefused,
                autoReviewsRulesOnly: auto.reviewsRulesOnly, automaticMode: mode.rawValue,
                hostAutocorrect: hostAutocorrect, helperPid: info.pid, orphansReaped: info.orphansReaped,
                axOptInActive: axInfo.active, axOptInUnsupported: axInfo.unsupported,
                reviewSkips: auto.skips, reviewRefusals: auto.reviewRefusals, reviewsOffered: auto.reviewsOffered, lastReviewSkip: auto.lastReviewNote,
                helperOverride: info.helperOverride, breakerOpen: info.breakerOpen, breakerTrips: info.breakerTrips,
                lastRewriteSkip: auto.lastRewriteSkip, latencySamples: latency.count,
                latencyP50Ms: latency.count == 0 ? nil : latency.p50 * 1000, latencyP95Ms: latency.count == 0 ? nil : latency.p95 * 1000,
                buildEpoch: epoch, phaseSamples: phaseWindow.count, phaseP50Ms: phaseWindow.p50Milliseconds,
                lastReviewPhasesMs: lastPhases?.milliseconds,
                reviewStaleTyping: auto.reviewStaleTyping, reviewStaleText: auto.reviewStaleText, reviewsCarried: auto.reviewsCarried, reviewCacheHits: auto.reviewCacheHits, appReviews: auto.appReviews,
                updatedAt: Date().timeIntervalSince1970)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: statusURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try? data.write(to: statusURL, options: .atomic)
        }
    }
}


/// RW3: the AX glyph rects of one field's text, one UTF-16 unit at a time (`wordBounds` over a one-unit range at the caret).
/// Read on the strike queue only; the sentence line is drawn after the rewrite has landed.
private struct LuskoWriterWriterGlyphs: LuskoWriterSentenceGlyphSource {
    let writer: LuskoWriterWriter
    let pid: pid_t
    let units: [UInt16]

    init(writer: LuskoWriterWriter, pid: pid_t, text: String) {
        self.writer = writer
        self.pid = pid
        self.units = Array(text.utf16)
    }

    func glyphRect(atUTF16 index: Int) -> CGRect? {
        guard units.indices.contains(index) else { return nil }
        let unit = String(decoding: [units[index]], as: UTF16.self)
        return writer.wordBounds(pid: pid, bufferUTF16Count: units.count, wordStart: index, newWord: unit, budget: 0.02)
    }
}
