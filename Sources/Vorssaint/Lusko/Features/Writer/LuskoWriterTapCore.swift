// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §3, §4.1, §6.4). TEST-LINKED. The input layer's brain, taken out of `Live/LuskoWriterTap.swift`
// so the simulated host (Tests/LuskoWriterHostSim.swift) drives the REAL code (STRIKE_INPUT_LAYER_REVIEW.md section 4). Nothing here
// touches the window server: the live `LuskoWriterTap` subclass owns the CGEvent tap, the AppKit observers and the status file, decodes each
// system event and calls `process`. A key Strike posts itself goes back out through a `LuskoWriterKeyReplaying` sink (the live one posts
// CGEvents, the sim's feeds its field).
//
// Every key is reduced to a `LuskoWriterKeyEvent` and fed to the pure `LuskoWriterInput.handle`, which maintains the shadow buffer and computes
// the Return facts. `process` never blocks. It returns "swallow" EXCEPT on three paths (WPW-5), each ending in the event being delivered or
// deliberately handed back:
//   * T1 hold: an unmodified Return that Strike may fix is swallowed, and keys typed while it is held are queued; the Return and then the
//     queued keys are replayed, in order, by `releaseHold` (a 250 ms watchdog in the flow makes delivery unconditional).
//   * Cmd-Z right after one of Strike's own fixes is swallowed and turned into the revert (LuskoWriterUndo).
//   * A key typed during a write (beginWrite) is queued and replayed after it.
// A key Strike posted itself is never held, queued or swallowed. Nothing typed is ever logged.

import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Where replayed keys go: the live sink posts CGEvents, the simulated host feeds its field.
protocol LuskoWriterKeyReplaying: AnyObject {
    func post(keyCode: Int, flags: UInt64, characters: String?)
}

extension LuskoWriterKeyReplaying {
    func post(keyCode: Int, flags: UInt64) { post(keyCode: keyCode, flags: flags, characters: nil) }
}

/// One system event, decoded by whoever owns the real tap (or the sim).
struct LuskoWriterRawInput {
    enum Kind { case keyDown, keyUp, mouseDown }
    var kind: Kind
    var key = LuskoWriterKeyEvent()
    /// `LuskoWriterTapCore.replayableFlags` of the event's flags.
    var flags: UInt64 = 0
}

class LuskoWriterTapCore {
    /// A review or rewrite offer is waiting for its accept key (set by the live flow; false when nothing is pending).
    var offerPending: () -> Bool = { false }
    /// The accept chord was pressed while an offer was pending (called on the tap's thread; the live side hops to the main thread).
    var onOfferAccept: (() -> Void)?
    struct Config: Equatable {
        var settings = LuskoWriterSettings()
        var paused = false
        var ownBundleID = Bundle.main.bundleIdentifier ?? "cloud.noet.lusko"
    }

    /// Counts only: nothing typed is ever recorded here (§9). Written to `tap-status.json` for the live check.
    struct Stats: Codable, Equatable {
        var running = false
        /// What the last feature sync decided: Strike wanted the tap, and Accessibility was (not) granted. These
        /// let the live check tell "no grant" from "the feature never synced".
        var wanted = false
        var accessibilityTrusted = false
        var disabledByTimeout = 0
        var disabledByUserInput = 0
        var rearmed = 0
        /// Times the two-second heartbeat found the tap disabled and switched it back on.
        var heartbeatRearms = 0
        var keysSeen = 0
        var bufferedUTF16 = 0
        var resets = 0
        var secureInputKeys = 0
        var returnsSeen = 0
        var returnsPassedByPolicy = 0
        var updatedAt: TimeInterval = 0
    }

    /// What the tap saw on a Return in a buffering mode. WPW-5 turns this into a hold decision.
    struct ReturnEvent {
        let bundleID: String
        let pid: pid_t
        let text: String
        let facts: LuskoWriterReturnPolicy.Facts
        let mode: LuskoWriterMode
    }

    /// A Return the tap is holding: everything the flow needs to decide, nothing it has to ask the tap for.
    typealias HeldReturn = LuskoWriterHeldReturn

    /// A key typed while a Return was held. Replayed by key code and modifier flags after the Return.
    struct QueuedKey {
        let keyCode: Int
        let flags: UInt64
        let event: LuskoWriterKeyEvent
    }

    /// What was just typed, for T2 and T3. Callbacks run on the tap thread and must only schedule work.
    struct Typed {
        let text: String
        let bundleID: String
        let pid: pid_t
        let mode: LuskoWriterMode
        let settings: LuskoWriterSettings
        /// The key just typed was a space after a sentence terminator (T2).
        let finishedSentence: Bool
        /// The key just typed finished a word (WPW-7, Automatic): a boundary key right after a letter.
        let wordFinished: Bool
        /// `systemUptime` of the key: the clock the boundary-to-fix latency (A1) and the debounce start from.
        var at: TimeInterval = 0
    }

    // MARK: state shared between the tap thread and the main thread (all under `lock`)

    let lock = NSLock()
    var shadow = LuskoWriterShadow() {
        didSet { trackObservedMark(old: oldValue.text, new: shadow.text) }
    }
    /// STEP 2: the field the shadow is being typed into, as last read from Accessibility at a word boundary (nil until one was read).
    var session: LuskoWriterFieldSession?
    /// UTF-16 length of the shadow's prefix that was in the session's field at the last look. Keys after it may belong to another field.
    var observedMark = 0
    private var nextSessionID = 0
    var config = Config()
    var frontmostBundleID = ""
    var frontmostPID: pid_t = 0
    var ownWindowKey = false
    /// Under `lock`: the focused element belongs to a covered app, as of the last look (`refreshFocusOwner`). Treated as locked.
    private var coveredFocus = false
    var inputMethodActive = false
    var selfPostUntil: TimeInterval = 0
    var stats = Stats()
    var lastPrewarm: TimeInterval = 0
    /// Counted per key code: two unreleased presses of one key owe two swallows (a Set lost one).
    var swallowedKeyUps = LuskoWriterSwallowBook()
    var undo = LuskoWriterUndoBook()
    /// WPW-7 delta: real keys seen (never Strike's own) and when the last one came, for the debounce, "no fix while keys are
    /// arriving fast", the model's 400 ms idle and the G11 staleness check.
    var realKeyCount = 0
    var lastRealKeyAt: TimeInterval = 0

    /// The hold machine has its own lock; `lock` is never held while a path calls out of the tap.
    let hold: LuskoWriterHoldController<QueuedKey>
    var replayer: LuskoWriterKeyReplaying

    let book: LuskoWriterCapabilityBook
    let clock: () -> TimeInterval
    /// Secure input is asked of the system once per key by the live tap; the sim scripts it.
    var secureInputProbe: () -> Bool = { IsSecureEventInputEnabled() }
    /// Whether the focused element belongs to a "never learn from" app: its floating panel takes the keys while another app stays in front.
    /// Asks Accessibility, so it is never called on the tap thread.
    var focusOwnerCovered: () -> Bool = { false }
    /// Runs the look and then what the key would start, in key order. The live tap moves it to its own queue (`lookAtFocusOffTheTapThread`).
    var ownerAsync: (@escaping () -> Void) -> Void = { $0() }

    func lookAtFocusOffTheTapThread(covered: @escaping () -> Bool = { LuskoFocusedOwner.isCovered() }) {
        let queue = DispatchQueue(label: "Lusko Writer focus owner", qos: .userInteractive)
        focusOwnerCovered = covered
        ownerAsync = { queue.async(execute: $0) }
    }

    /// Looks, and drops everything buffered when the answer changes to covered or back. Never on the tap thread.
    @discardableResult
    func refreshFocusOwner() -> Bool {
        let covered = focusOwnerCovered()
        var askEnded = false
        lock.withLock {
            guard covered || coveredFocus else { return }
            coveredFocus = covered
            shadow.reset(.focusChanged)
            undo.clear()
            stats.bufferedUTF16 = 0
            askEnded = covered && hold.phase == .awaitingSecondReturn
        }
        if askEnded {
            hold.endAwaiting()
            onAskEnded?()
        }
        return covered
    }

    /// Main-thread callbacks.
    var onPrewarm: (() -> Void)?
    var onReturn: ((ReturnEvent) -> Void)?
    /// Tap-thread callbacks of the Sentence-end flow (WPW-5). Each must only schedule work and return.
    var onHold: ((HeldReturn) -> Void)?
    var onTyped: ((Typed) -> Void)?
    /// WPW-8 (design 1.5): a key or click that clears the red lines on screen (Return, arrows, Home/End/Page, a mouse down).
    var onCancelLines: (() -> Void)?
    var onUndo: ((LuskoWriterUndoRecord) -> Void)?
    /// The second Return (or any other input) ended the ask-first wait.
    var onAskEnded: (() -> Void)?
    /// SENTENCE REVIEW: a plain Return passed to the app (it was not held). Runs on the tap thread; must only schedule work.
    var onReturnPassed: ((ReturnEvent) -> Void)?
    /// Posts the main-thread callbacks. The live tap hops to the main queue; the sim runs them in its own scheduler.
    var mainAsync: (@escaping () -> Void) -> Void = { work in DispatchQueue.main.async(execute: work) }
    // The pop-up question (a completion menu, a candidate bar) is a window-list call and is NOT asked here: it ran on this
    // thread for every Return and held each one for its duration (I-L). The hold worker asks it (`LuskoWriterHoldRunner`).
    /// Whether Strike may hold a Return at all. Off until the flow is wired.
    var holdsReturns = false

    init(book: LuskoWriterCapabilityBook, replayer: LuskoWriterKeyReplaying,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         hold: LuskoWriterHoldController<QueuedKey>? = nil) {
        self.book = book
        self.replayer = replayer
        self.clock = clock
        self.hold = hold ?? LuskoWriterHoldController<QueuedKey>(clock: clock)
    }

    /// Keeps `observedMark` inside the part of the shadow that did not change: an append moves nothing, a backspace or a replacement pulls it
    /// back to where the old and the new text part. Called under `lock` by the property observer.
    private func trackObservedMark(old: String, new: String) {
        guard observedMark > 0, old != new, !new.utf16.starts(with: old.utf16) else { return }
        var common = 0
        var a = old.utf16.makeIterator(), b = new.utf16.makeIterator()
        while let x = a.next(), let y = b.next(), x == y { common += 1 }
        observedMark = min(observedMark, common)
    }

    /// STEP 2: a word boundary re-read the focused element. The same field as at the last look moves the observed point; another field (or
    /// the first look) drops what was typed before the last look and keeps what was typed since only as far as the field's own text agrees.
    func reconcileSession(identity: LuskoWriterFieldIdentity, fieldTail: String?, relaxed: Bool = false) -> LuskoWriterSessionChange {
        lock.withLock {
            if let current = session, current.identity == identity {
                observedMark = shadow.utf16Count
                return .same
            }
            // Relaxed identity (an app read through the accessibility opt-in): another element hash in the SAME window of the same process is the
            // same field when what the keys typed is what the field now ends with.
            if relaxed, var current = session, current.identity.pid == identity.pid, current.identity.window != 0,
               current.identity.window == identity.window, let fieldTail, !shadow.text.isEmpty,
               LuskoWriterAX.hostFolded(fieldTail).hasSuffix(LuskoWriterAX.hostFolded(String(shadow.text.suffix(min(12, shadow.text.count))))) {
                current.identity = identity
                session = current
                observedMark = shadow.utf16Count
                return .same
            }
            let units = Array(shadow.text.utf16)
            let segment = String(decoding: units[min(observedMark, units.count)...], as: UTF16.self)
            let kept = LuskoWriterSessionReconcile.kept(segment: segment, fieldTail: fieldTail)
            nextSessionID += 1
            session = LuskoWriterFieldSession(id: nextSessionID, identity: identity, generation: (session?.generation ?? 0) + 1)
            undo.clear()
            if kept != shadow.text { shadow.restore(kept) }
            observedMark = shadow.utf16Count
            return .newField(kept: kept)
        }
    }

    var snapshotStats: Stats { lock.withLock { stats } }
    /// The text currently buffered, for tests of the live path only. Never logged.
    var bufferedCharacterCount: Int { lock.withLock { shadow.utf16Count } }

    /// Recorded on every feature sync, whether or not a tap could be created.
    func recordSyncState(wanted: Bool, accessibilityTrusted: Bool) {
        lock.withLock {
            stats.wanted = wanted
            stats.accessibilityTrusted = accessibilityTrusted
        }
    }

    func configure(_ new: Config) {
        lock.withLock {
            guard config != new else { return }
            config = new
            // A changed rule may mean this app is now Off or Manual: nothing typed under the old rule survives.
            shadow.reset(.disabled)
        }
    }

    /// Opens the window in which keys posted by this process are Strike's own typing, not a snippet expansion.
    func openSelfPostWindow(seconds: TimeInterval = 1.0) {
        lock.withLock { selfPostUntil = clock() + seconds }
    }

    /// After a key-plan write the buffer follows what Strike put on screen.
    func applyToShadow(_ plan: LuskoWriterKeyPlan) {
        lock.withLock { shadow.apply(plan) }
    }

    /// The current buffer, for a writer that is about to fix it. Memory only; callers must not log it.
    func currentShadowText() -> (text: String, bundleID: String, pid: pid_t) {
        lock.withLock { (shadow.text, frontmostBundleID, frontmostPID) }
    }

    /// The tap stopped (pause, Strike off): nothing typed survives.
    func tapStopped() {
        lock.withLock {
            shadow.reset(.disabled)
            stats.running = false
        }
    }

    // MARK: what the live observers tell the brain (main thread in the app, the sim's scheduler in tests)

    func setFrontmost(bundleID: String, pid: pid_t) {
        lock.withLock {
            frontmostBundleID = bundleID
            frontmostPID = pid
            shadow.reset(.appChanged)
            undo.clear()
        }
        if hold.phase == .awaitingSecondReturn {
            hold.endAwaiting()
            onAskEnded?()
        }
    }

    /// The focused window or field changed under the typist: what the keyboard typed before belongs to another field.
    func noteFocusChanged() {
        lock.withLock { shadow.reset(.focusChanged) }
    }

    func setOwnWindowKey(_ key: Bool) { lock.withLock { ownWindowKey = key } }

    func setInputMethodActive(_ active: Bool) {
        lock.withLock {
            inputMethodActive = active
            if active { shadow.reset(.inputMethod) }
        }
    }

    /// Modifier bits worth carrying across. Everything else (non-coalesced, source flags) belongs to the original event.
    private static let carried: UInt64 = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlphaShift.rawValue
        | CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskNumericPad.rawValue

    static func replayableFlags(_ raw: UInt64) -> UInt64 { raw & carried }

    // MARK: the callback

    /// A key-up whose key-down Strike swallowed is swallowed too; Strike's own key-ups always pass. True = swallow.
    func processKeyUp(keyCode: Int, postedByUs: Bool) -> Bool {
        if postedByUs { return false }
        return lock.withLock { swallowedKeyUps.consume(keyCode) }
    }

    /// One key-down or mouse-down, already decoded. True = the event must be swallowed (never delivered to the app).
    func process(_ input: LuskoWriterRawInput, secure: Bool) -> Bool {
        var key = input.key
        if input.kind == .mouseDown { key.kind = .mouseDown }
        let now = clock()
        let flagsRaw = input.flags
        // A key Strike posted reached the tap: the replay waits for exactly this before real keys may pass (I-K).
        if input.kind == .keyDown, key.postedByUs { hold.notePostedSeen() }
        let isRealKey = key.kind == .keyDown && !key.postedByUs
        let isPlainReturn = isRealKey && LuskoWriterKeyCode.isReturn(key.keyCode) && key.isUnmodified

        // The accept chord of a pending offer is taken HERE, before anything treats the key as typing (which would dismiss the offer) and
        // whatever the event's source: a scripted or posted chord never reaches the registered hot key. It is swallowed, key-up included.
        if isRealKey, key.kind == .keyDown, offerPending() {
            let binding = lock.withLock { config.settings.hotkeyBindings[.accept] ?? .none }
            if LuskoWriterOfferKeyPlan.isAcceptChord(binding: binding, keyCode: key.keyCode, shift: key.shift, control: key.control,
                                                      option: key.option, command: key.command) {
                lock.withLock { swallowedKeyUps.swallow(key.keyCode) }
                onOfferAccept?()
                return true
            }
        }

        // A real key during a hold (or the replay that follows it) joins the queue and arrives after the Return.
        // Strike's own posted keys are never queued.
        if isRealKey, hold.offer(QueuedKey(keyCode: key.keyCode, flags: flagsRaw, event: key)) {
            lock.withLock { swallowedKeyUps.swallow(key.keyCode) }
            return true
        }

        var prewarm = false
        var returnEvent: ReturnEvent?
        var swallow = false
        var held: HeldReturn?
        var undoRecord: LuskoWriterUndoRecord?
        var typed: Typed?
        var askEnded = false
        lock.withLock {
            let resolution = config.settings.resolve(
                bundleID: frontmostBundleID, secureInput: secure, ownWindowKey: ownWindowKey,
                autoDowngraded: book.isDowngraded(frontmostBundleID), ownBundleID: config.ownBundleID)
            let active = config.settings.enabled && !config.paused
            let context = LuskoWriterInputContext(
                active: active,
                mode: coveredFocus ? .off : resolution.mode,
                secureInput: secure,
                inputMethodActive: inputMethodActive,
                inSelfPostWindow: now < selfPostUntil)

            // Cmd-Z straight after a Strike fix is the revert, once, while it is fresh and nothing else was typed.
            if isRealKey, active, !secure,
               LuskoWriterUndoBook.isUndoShortcut(keyCode: key.keyCode, command: key.command, shift: key.shift,
                                                  option: key.option, control: key.control),
               let record = undo.take(now: now, pid: frontmostPID) {
                undoRecord = record
                swallowedKeyUps.swallow(key.keyCode)
                swallow = true
                return
            }

            if isRealKey { realKeyCount += 1; lastRealKeyAt = now }

            // The ask-first wait: a second plain Return is the user's "send" and passes; anything else ends the ask.
            var secondReturn = false
            if isRealKey || key.kind == .mouseDown {
                if hold.phase == .awaitingSecondReturn {
                    if isPlainReturn { secondReturn = hold.consumeAwaiting() } else { hold.endAwaiting() }
                    askEnded = true
                }
                if secondReturn { undo.clear() } else { undo.noteKey() }
            }

            let outcome = LuskoWriterInput.handle(key, context: context, shadow: &shadow)
            if key.kind == .keyDown { stats.keysSeen += 1 }
            if secure, key.kind == .keyDown { stats.secureInputKeys += 1 }
            stats.bufferedUTF16 = shadow.utf16Count
            stats.resets = shadow.resetCount
            if outcome.wantsPrewarm, now - lastPrewarm > 1.0 {
                lastPrewarm = now
                prewarm = true
            }
            if let facts = outcome.returnFacts {
                stats.returnsSeen += 1
                let seen = facts
                if LuskoWriterReturnPolicy.interceptBlocker(text: outcome.returnText, facts: seen) != nil {
                    stats.returnsPassedByPolicy += 1
                } else if isPlainReturn, holdsReturns, !secondReturn, Self.holdsReturn(in: resolution.mode),
                          config.settings.automaticMode == .word,
                          let id = hold.begin() {
                    swallow = true
                    swallowedKeyUps.swallow(key.keyCode)
                    held = HeldReturn(id: id, bundleID: frontmostBundleID, pid: frontmostPID, text: outcome.returnText,
                                      facts: seen, mode: resolution.mode, settings: config.settings,
                                      keyCode: key.keyCode, flags: flagsRaw, started: now)
                }
                returnEvent = ReturnEvent(bundleID: frontmostBundleID, pid: frontmostPID, text: outcome.returnText,
                                          facts: seen, mode: resolution.mode)
            }
            if outcome.buffered, LuskoWriterInput.buffers(resolution.mode) {
                let line = shadow.text
                let ended = key.characters == " " && LuskoWriterTerminatorPlanner.finishedSentence(in: line) != nil
                let wordEnded = LuskoWriterAutomatic.isBoundary(key.characters) && LuskoWriterAutomatic.finishedWord(in: line) != nil
                typed = Typed(text: line, bundleID: frontmostBundleID, pid: frontmostPID, mode: resolution.mode,
                              settings: config.settings, finishedSentence: ended, wordFinished: wordEnded, at: now)
            }
        }
        if askEnded { onAskEnded?() }
        if key.kind == .mouseDown || (isRealKey && LuskoWriterStrikeLine.event(forKeyCode: key.keyCode).map(LuskoWriterStrikeLine.cancelsLines) == true) {
            onCancelLines?()
        }
        if prewarm { mainAsync { [weak self] in self?.onPrewarm?() } }
        if let undoRecord { onUndo?(undoRecord) }
        // The hold arms its watchdog at once; the flow looks at the focus itself before it reads or writes anything.
        if let held { onHold?(held) }
        // What was typed goes on only once the focus is known not to be a covered app's.
        if isRealKey || key.kind == .mouseDown {
            ownerAsync { [weak self] in
                guard let self, !self.refreshFocusOwner() else { return }
                if let returnEvent {
                    self.mainAsync { [weak self] in self?.onReturn?(returnEvent) }
                    if held == nil, isPlainReturn { self.onReturnPassed?(returnEvent) }
                }
                if let typed { self.onTyped?(typed) }
            }
        }
        return swallow
    }

    /// Sentence-end and Automatic fix at Return; terminals fix the final mark only; Manual and Off never hold.
    private static func holdsReturn(in mode: LuskoWriterMode) -> Bool {
        switch mode {
        case .sentenceEnd, .automatic, .endingOnly: return true
        case .manual, .off: return false
        }
    }

    // MARK: flow helpers (any thread)

    /// Delivers a held Return: the Return itself (unless Strike is waiting for a second press), then the keys typed
    /// meanwhile, in order. `restoreShadow` puts the fixed line back into the buffer for the ask-first wait.
    @discardableResult
    func releaseHold(_ held: HeldReturn, outcome: LuskoWriterHoldOutcome, watchdog: Bool = false,
                     restoreShadow: String? = nil, posted: (() -> Void)? = nil) -> Bool {
        hold.release(held.id, outcome: outcome, watchdog: watchdog, afterRelease: { [self] in
            if let restoreShadow { lock.withLock { shadow.restore(restoreShadow) } }
        }, posted: posted, feed: feedQueued, post: postReplayStep(returnKeyCode: held.keyCode, returnFlags: held.flags))
    }

    /// Ends a write opened with `hold.beginWrite()`: waits for the tap to see the keys the write posted, then replays the real
    /// keys typed meanwhile (I-K, for Automatic and T2). Call it AFTER the shadow was updated for the write.
    func finishWrite(_ id: Int) {
        hold.finishWrite(id, feed: feedQueued, post: postReplayStep(returnKeyCode: 0, returnFlags: 0))
    }

    var feedQueued: (QueuedKey) -> Void {
        { [self] queued in
            lock.withLock {
                // Rebuilt per key: the frontmost app may have changed during the hold.
                let secure = secureInputProbe()
                let resolution = config.settings.resolve(
                    bundleID: frontmostBundleID, secureInput: secure, ownWindowKey: ownWindowKey,
                    autoDowngraded: book.isDowngraded(frontmostBundleID), ownBundleID: config.ownBundleID)
                let context = LuskoWriterInputContext(
                    active: config.settings.enabled && !config.paused, mode: coveredFocus ? .off : resolution.mode,
                    secureInput: secure, inputMethodActive: inputMethodActive, inSelfPostWindow: true)
                LuskoWriterInput.handle(queued.event, context: context, shadow: &shadow)
                // Typed during the hold: the line is no longer exactly what the fix left, so Cmd-Z is the app's.
                undo.noteKey()
                stats.bufferedUTF16 = shadow.utf16Count
            }
        }
    }

    func postReplayStep(returnKeyCode: Int, returnFlags: UInt64) -> (LuskoWriterReplayStep<QueuedKey>) -> Void {
        { [self] step in
            openSelfPostWindow()
            switch step {
            case .returnKey: replayer.post(keyCode: returnKeyCode, flags: returnFlags, characters: nil)
            case .key(let queued): replayer.post(keyCode: queued.keyCode, flags: queued.flags, characters: queued.event.characters)
            }
        }
    }

    /// Replaces the buffer with `new` only if it still holds `expected` (nothing was typed since). False = reset.
    @discardableResult
    func replaceShadow(expected: String, with new: String) -> Bool {
        lock.withLock {
            guard shadow.text == expected else { shadow.reset(.ownPostedKey); return false }
            shadow.restore(new)
            return true
        }
    }

    /// Like `replaceShadow`, but a buffer that no longer holds `expected` is left as it is. A re-sync that lost a race with a key
    /// the person typed must look again, not throw away the letters that arrived.
    @discardableResult
    func replaceShadowIfUnchanged(expected: String, with new: String) -> Bool {
        lock.withLock {
            guard shadow.text == expected else { return false }
            shadow.restore(new)
            return true
        }
    }

    /// How many real keys have been typed and when the last came (`systemUptime`).
    func keyActivity() -> (count: Int, lastAt: TimeInterval) { lock.withLock { (realKeyCount, lastRealKeyAt) } }

    /// The state G11 compares before and after a model job: key count and the buffer.
    func staleSnapshot() -> LuskoWriterStaleSnapshot { lock.withLock { LuskoWriterStaleSnapshot(keyCount: realKeyCount, line: shadow.text) } }

    /// After a write that failed, or a field found foreign: whatever the shadow believed is not to be trusted.
    func resetShadow(_ reason: LuskoWriterShadow.ResetReason) { lock.withLock { shadow.reset(reason) } }
    var lastResetReason: LuskoWriterShadow.ResetReason? { lock.withLock { shadow.lastReset } }
    /// What a sentence review needs to decide whether it may run now, resolved the way the tap resolves each key.
    func reviewContext() -> (settings: LuskoWriterSettings, bundleID: String, pid: pid_t, mode: LuskoWriterMode, active: Bool) {
        lock.withLock {
            let resolution = config.settings.resolve(
                bundleID: frontmostBundleID, secureInput: secureInputProbe(), ownWindowKey: ownWindowKey,
                autoDowngraded: book.isDowngraded(frontmostBundleID), ownBundleID: config.ownBundleID)
            return (config.settings, frontmostBundleID, frontmostPID, coveredFocus ? .off : resolution.mode,
                    config.settings.enabled && !config.paused)
        }
    }

    /// The last up to `count` characters of the shadow: the keys that may still be on their way into the field.
    /// The review wrote `after` where the shadow holds `before`: keep the shadow (the key log) in step if it still holds the sentence.
    func applyReview(before: String, after: String) {
        lock.withLock {
            guard let r = shadow.text.range(of: before, options: .backwards) else { return }
            shadow.restore(shadow.text.replacingCharacters(in: r, with: after))
        }
    }

    func shadowTail(_ count: Int) -> String { lock.withLock { String(shadow.text.suffix(count)) } }

    func shadowEquals(_ line: String) -> Bool { lock.withLock { shadow.text == line } }
    /// The buffer right now (WPW-7: how much was typed after a word, for the ambiguity window).
    func currentLine() -> String { lock.withLock { shadow.text } }
    func storeUndo(_ record: LuskoWriterUndoRecord) { lock.withLock { undo.store(record) } }
    func clearUndo() { lock.withLock { undo.clear() } }
    /// Words whose fix the user reverted twice this session (the pipeline's G9 refuses them).
    var ignoredWords: Set<String> { lock.withLock { undo.ignoredWords } }

    /// WPW-8: whether the panel's Undo may be offered right now (record young enough, no key or click since, and the app
    /// the fix was written in is still the frontmost one).
    func canUndoFromPanel() -> Bool {
        lock.withLock { undo.canUndoFromPanel(now: clock(), pid: frontmostPID) }
    }

    /// WPW-8: takes the record for the panel's Undo under the same rules; nil when it may no longer be reverted.
    func takePanelUndo() -> LuskoWriterUndoRecord? {
        lock.withLock { undo.takeForPanel(now: clock(), pid: frontmostPID) }
    }
}

extension LuskoWriterTapCore: LuskoWriterRewriteTapping {
    func beginWriteHold() -> Int? { hold.beginWrite() }
    func endWriteHold(_ id: Int) { finishWrite(id) }
    var isHolding: Bool { hold.isHolding }
    var lastKeyAt: TimeInterval { keyActivity().lastAt }
}
