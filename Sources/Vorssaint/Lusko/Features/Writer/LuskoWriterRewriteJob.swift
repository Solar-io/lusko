// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 6 L3, section 7 decisions 3, 4 and 7). The automatic sentence rewrite as
// ONE synchronous job, with every side effect behind a seam so it is unit-tested with fakes:
//
//   * the tap (what is typed, whether the keyboard is busy, the shadow line, the undo book),
//   * the writer (the AX range write, verified against the field),
//   * the engine (the RW1 rewriter's LuskoWriterCompleting).
//
// The lane (`Live/LuskoWriterRewriteLane.swift`) only schedules this job after the idle window and passes it the live gate.
//
// Rules, in order (each returns the skip code it is counted under; nothing here logs text):
//   1. the buffer must END a finished sentence (end mark, then the caret)          -> silent when not
//   2. the keyboard must be free                                                    -> keyboard-busy
//   3. the app needs a profile; without 'apply without a key' the rewrite is an OFFER (decision 9)  -> no-profile / offer-*
//   4. the sentence must not be suppressed (three undos of it, decision 4)          -> suppressed
//   5. a ready engine must exist; no engine (or a busy one) is silent              -> silent
//   6. RW1 rewriter: pre-gate, masking, guards, post-gate, stale drop              -> its own code
//   7. the job is still current, the shadow still equals the line the model saw    -> stale
//   8. the write is verified against the field (AX range)                          -> field-mismatch / write-failed
//   9. shadow updated, ONE undo record for the whole sentence (before = whole line)
//
// Dictionary words reach the rewriter as protected spans (G9).

import CryptoKit
import Foundation

/// The writer's AX range write, as the job needs it. `LuskoWriterWriter` conforms; tests use a fake.
protocol LuskoWriterRewriteWriting: AnyObject {
    var lastMismatch: LuskoWriterAXVerification.Reason? { get set }
    var lastObservation: LuskoWriterObservation? { get set }
    func writeWordByRange(bundleID: String, pid: Int32, shadowText: String, wordRange: Range<Int>, replacement: String,
                          fixedText: String, budget: TimeInterval) -> LuskoWriterWriteOutcome
    func focusedElementID(pid: Int32, budget: TimeInterval) -> Int?
}

extension LuskoWriterWriter: LuskoWriterRewriteWriting {}

/// The tap's state the job reads and changes. `LuskoWriterTap` conforms (in the lane file); tests use a fake.
protocol LuskoWriterRewriteTapping: AnyObject {
    var isHolding: Bool { get }
    var lastKeyAt: TimeInterval { get }
    func currentLine() -> String
    func shadowEquals(_ line: String) -> Bool
    func replaceShadow(expected: String, with new: String) -> Bool
    func storeUndo(_ record: LuskoWriterUndoRecord)
    /// Opens the write hold (I3); nil when something else owns the keyboard. A tap without a hold machine returns 0 and ignores the end.
    func beginWriteHold() -> Int?
    func endWriteHold(_ id: Int)
}

extension LuskoWriterRewriteTapping {
    func beginWriteHold() -> Int? { 0 }
    func endWriteHold(_ id: Int) {}
}

/// Three undos of a rewrite of the same sentence suppress that sentence for good (the same rule as a word's third revert, plan 2.5).
/// Keyed by a SHA-256 of the sentence, so the store never holds the text. In memory: cleared on quit.
final class LuskoWriterRewriteSuppression {
    static let undoLimit = 3

    private let lock = NSLock()
    private var undos: [String: Int] = [:]
    private var suppressed: Set<String> = []

    static func key(for sentence: String) -> String {
        SHA256.hash(data: Data(sentence.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func isSuppressed(_ key: String) -> Bool { lock.withLock { suppressed.contains(key) } }

    /// Counts one undo of a rewrite of `key`. True when this undo is the one that suppresses the sentence.
    @discardableResult
    func recordUndo(_ key: String) -> Bool {
        lock.withLock {
            let count = (undos[key] ?? 0) + 1
            undos[key] = count
            guard count >= Self.undoLimit, !suppressed.contains(key) else { return false }
            suppressed.insert(key)
            return true
        }
    }
}

struct LuskoWriterRewriteJobInput {
    var line: String
    var bundleID: String
    var pid: pid_t
    /// The profile the app's rewrites aim at, or nil when none is usable.
    var profile: LuskoWriterProfile?
    /// Whether this profile may land without a key (decision 4c).
    var autoApply: Bool
    /// The person's dictionary words: protected spans in the rewrite (G9).
    var dictionaryWords: Set<String>
    /// Why an OFFER may not be made here (excluded app, secure field, IME composition), or nil. Only read when `autoApply` is off.
    var offerBlock: String? = nil
    /// How long an offer stays up, `LuskoWriterSettings.waitingSeconds` (read only when an offer is made).
    var noteSeconds: TimeInterval = LuskoWriterOfferBook.lifetime
}

enum LuskoWriterRewriteJobResult: Equatable {
    /// Landed. `sentence` is the rewritten sentence's UTF-16 range inside `line`; `before` is the sentence as typed.
    case landed(line: String, sentence: Range<Int>, before: String, after: String)
    /// Decision 9: a larger change is not written. It is stored as the pending offer (the book has it) for the person to accept.
    case offered(LuskoWriterPendingOffer)
    /// Not landed, counted under `code`.
    case skipped(String)
    /// Nothing to do, nothing to count: no finished sentence, or no ready engine.
    case silent
}

final class LuskoWriterRewriteJob {
    private let tap: LuskoWriterRewriteTapping
    private let writer: LuskoWriterRewriteWriting
    private let suppression: LuskoWriterRewriteSuppression
    private let now: () -> TimeInterval
    /// The pending offer and the no-re-offer / suppression memory (decision 9).
    let offers: LuskoWriterOfferBook

    init(tap: LuskoWriterRewriteTapping, writer: LuskoWriterRewriteWriting, suppression: LuskoWriterRewriteSuppression,
         offers: LuskoWriterOfferBook? = nil, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.tap = tap
        self.writer = writer
        self.suppression = suppression
        self.now = now
        self.offers = offers ?? LuskoWriterOfferBook(now: now)
    }

    /// `isCurrent` is false once typing has superseded this job (the lane's generation). It is read before the write and inside
    /// the rewriter's live check, so a key typed while the model works drops the answer.
    func run(_ input: LuskoWriterRewriteJobInput, engine: LuskoWriterCompleting?, isCurrent: @escaping () -> Bool) -> LuskoWriterRewriteJobResult {
        let line = input.line
        guard let range = LuskoWriterStrikeSentence.lastSentence(in: line), Self.endsBuffer(line, after: range) else { return .silent }
        guard !tap.isHolding else { return .skipped("keyboard-busy") }
        guard let profile = input.profile else { return .skipped("no-profile") }

        let sentence = Self.text(line, range)
        let key = LuskoWriterRewriteSuppression.key(for: sentence)
        guard !suppression.isSuppressed(key) else { return .skipped("suppressed") }
        // Decision 9: without the per-profile 'apply without a key' switch the rewrite is an OFFER. Refuse it before the model is
        // asked when it could not be shown: a blocked field, a pending offer, a dismissed sentence, or an app that has had enough.
        if !input.autoApply {
            if let code = input.offerBlock ?? offers.blocked(bundleID: input.bundleID, key: key) { return offerSkip(code) }
        }
        guard let engine else { return .silent }

        let request = LuskoWriterRewriteRequest(sentence: sentence, key: "auto", caret: line.utf16.count, profile: profile,
                                                dictionaryWords: input.dictionaryWords, context: nil)
        let rewriter = LuskoWriterRewriter(engine: engine)
        let outcome = rewriter.rewrite(request, live: { [tap] in
            // A superseded job reads as a changed sentence, so the rewriter drops its answer as stale.
            guard isCurrent() else { return LuskoWriterRewriteLiveState(sentence: nil, caret: nil) }
            return Self.liveState(tap)
        })
        if case .rewritten(let text, _, _) = outcome {
            if !input.autoApply {
                return offer(text: text, line: line, range: range, before: sentence, key: key, input: input, profile: profile,
                             isCurrent: isCurrent)
            }
            return land(text: text, line: line, range: range, before: sentence, key: key, bundleID: input.bundleID, pid: input.pid,
                        isCurrent: isCurrent)
        }
        guard let code = LuskoWriterStrikeSentence.skipCode(outcome) else { return .silent }
        // An engine that is down or busy is silent (rules only carry on); every other reason is counted.
        return code == LuskoWriterRejectCode.engineUnavailable ? .silent : .skipped(code)
    }

    private func offerSkip(_ code: String) -> LuskoWriterRewriteJobResult {
        offers.noteSkip(code)
        return .skipped(code)
    }

    /// Stores the rewrite as the pending offer. Nothing is written. The same stale guard as a write applies: the shadow must still
    /// equal the line the model saw, so an offer is never made for text that has moved on.
    private func offer(text: String, line: String, range: Range<Int>, before: String, key: String, input: LuskoWriterRewriteJobInput,
                       profile: LuskoWriterProfile, isCurrent: () -> Bool) -> LuskoWriterRewriteJobResult {
        guard isCurrent(), tap.shadowEquals(line), !tap.isHolding else { return offerSkip("stale") }
        let pending = LuskoWriterPendingOffer(bundleID: input.bundleID, pid: input.pid, line: line, range: range, original: before,
                                              rewritten: text, profileID: profile.id, key: key)
        if let code = offers.present(pending, lifetime: input.noteSeconds) { return .skipped(code) }
        return .offered(offers.pending ?? pending)
    }

    /// Accepts an offer that `LuskoWriterOfferBook.takeForAccept` released: the verified AX range write, ONE undo record for the
    /// sentence. Refused as `stale` when anything was typed since (the shadow no longer equals the line the offer was made for).
    func apply(_ offer: LuskoWriterPendingOffer) -> LuskoWriterRewriteJobResult {
        land(text: offer.rewritten, line: offer.line, range: offer.range, before: offer.original, key: offer.key,
             bundleID: offer.bundleID, pid: offer.pid, isCurrent: { true })
    }

    private func land(text: String, line: String, range: Range<Int>, before: String, key: String, bundleID: String, pid: pid_t,
                      isCurrent: () -> Bool) -> LuskoWriterRewriteJobResult {
        guard isCurrent(), tap.shadowEquals(line), !tap.isHolding else { return .skipped("stale") }
        // The sentence is written under the same transaction as a word: real keys wait while the field is read, written and read back.
        guard let hold = tap.beginWriteHold() else { return .skipped("keyboard-busy") }
        defer { tap.endWriteHold(hold) }
        guard tap.shadowEquals(line) else { return .skipped("stale") }
        let units = Array(line.utf16)
        let plannedLine = String(decoding: units[0..<range.lowerBound], as: UTF16.self) + text
            + String(decoding: units[range.upperBound...], as: UTF16.self)
        writer.lastMismatch = nil
        writer.lastObservation = nil
        let newLine: String
        switch writer.writeWordByRange(bundleID: bundleID, pid: pid, shadowText: line, wordRange: range, replacement: text,
                                       fixedText: plannedLine, budget: LuskoWriterDeadline.manual) {
        case .sent(let corrected, _): newLine = corrected
        case .abortedMismatch: return .skipped("field-mismatch")
        default: return .skipped("write-failed")
        }
        guard tap.replaceShadow(expected: line, with: newLine) else { return .skipped("stale") }
        // One record for the whole sentence: one Cmd-Z restores `before`, and `sentenceKey` lets the third undo suppress it.
        tap.storeUndo(LuskoWriterUndoRecord(
            pid: pid, bundleID: bundleID, method: .axRange, before: line, after: newLine, anchor: newLine.utf16.count,
            at: now(), changedWords: [], elementID: writer.focusedElementID(pid: pid, budget: 0.03), sentenceKey: key))
        let after = range.lowerBound..<(range.lowerBound + text.utf16.count)
        return .landed(line: newLine, sentence: after, before: before, after: text)
    }

    // MARK: helpers

    /// The sentence must be the last thing in the buffer apart from spaces: nothing typed after its end mark.
    static func endsBuffer(_ line: String, after range: Range<Int>) -> Bool {
        Array(line.utf16)[range.upperBound...].allSatisfy { LuskoWriterStrikeSentence.isSpace($0) }
    }

    static func text(_ line: String, _ range: Range<Int>) -> String {
        String(decoding: Array(line.utf16)[range], as: UTF16.self)
    }

    /// What the rewriter re-reads before it lands: the sentence now and the caret (the end of the buffer).
    static func liveState(_ tap: LuskoWriterRewriteTapping) -> LuskoWriterRewriteLiveState {
        let line = tap.currentLine()
        let sentence = LuskoWriterStrikeSentence.lastSentence(in: line).map { text(line, $0) }
        return LuskoWriterRewriteLiveState(sentence: sentence, caret: line.utf16.count)
    }
}

/// The rewriter's code for "no engine answered": the job treats it as silent.
enum LuskoWriterRejectCode {
    static let engineUnavailable = LuskoWriterRewriteReject.engineUnavailable.rawValue
}
