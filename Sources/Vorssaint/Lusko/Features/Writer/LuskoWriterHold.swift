// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2 T1 Return hold-and-replay, §5.6). PURE and TEST-LINKED: Foundation only.
//
// The riskiest mechanism in the design, so its rules live here where unit tests can drive them with plain values:
//
//   Idle --begin--> Holding --beginWriting--> Writing --release--> Replaying --drain empty--> Idle | Awaiting
//                      \------------ release (pipeline said no change / error / 250 ms watchdog) ---/
//
//   * The Return is ALWAYS delivered: every path out of Holding either replays it or (ask-first, after the fix is
//     on screen) deliberately leaves it for the user's second Return. The watchdog cannot fire once writing began,
//     so the Return can never land in the middle of a fix.
//   * Keys typed while the Return is held, or while the replay is in progress, are queued and arrive AFTER the
//     Return, in the order typed. A key that arrives mid-replay joins the same queue, so ordering holds across
//     the hand-off from the tap thread to the worker.
//   * `LuskoWriterHoldController` owns the lock; the posting closure runs OUTSIDE it.
//   * Replaying ends when the TAP has SEEN the last key Strike posted, not when posting returned (I-K): the window server
//     delivers a posted key some milliseconds later, and a real key typed in that gap would otherwise overtake it. Every
//     key Strike posts is counted (`noteWillPost`), the tap reports each one it sees (`notePostedSeen`), and real keys
//     keep joining the queue until the count is back to zero, or 100 ms have passed (fail open: a lost event never
//     strands the keyboard). The same rule covers a key-plan write that has no Return (`beginWrite` / `finishWrite`).

import Foundation

/// What a held Return turns into.
enum LuskoWriterHoldOutcome: Equatable {
    /// Deliver the Return (after any fix) so the message is sent or the newline inserted.
    case sendReturn
    /// Ask-first: the fix is on screen; the user's NEXT Return sends it.
    case waitForSecondReturn
}

struct LuskoWriterHoldMachine<Event> {
    enum Phase: Equatable { case idle, holding, writing, replaying, awaitingSecondReturn }

    private(set) var phase = Phase.idle
    private(set) var currentID = 0
    private var queue: [Event] = []
    private var pendingOutcome = LuskoWriterHoldOutcome.sendReturn
    /// Keys Strike has posted that the tap has not yet seen.
    private(set) var outstanding = 0

    var isHolding: Bool { phase == .holding || phase == .writing || phase == .replaying }
    var isAwaitingSecondReturn: Bool { phase == .awaitingSecondReturn }

    /// Starts a hold. Nil unless idle: a Return that arrives while one is already held, replayed, or waiting for its
    /// second press is not a candidate for a new hold.
    mutating func begin() -> Int? {
        guard phase == .idle else { return nil }
        currentID += 1
        phase = .holding
        queue = []
        outstanding = 0
        return currentID
    }

    /// Starts a write that has no Return to hold (a key-plan fix at a word or sentence boundary): real keys typed while it
    /// is posted, and until the tap has seen its last key, are queued and replayed after it. Nil unless idle.
    mutating func beginWrite() -> Int? {
        guard phase == .idle else { return nil }
        currentID += 1
        phase = .replaying
        pendingOutcome = .sendReturn
        queue = []
        outstanding = 0
        return currentID
    }

    /// Strike is about to post `count` key-downs. Only counted while a hold or write is open.
    mutating func noteWillPost(_ count: Int) {
        guard isHolding, count > 0 else { return }
        outstanding += count
    }

    /// The tap saw one key-down that Strike posted.
    mutating func notePostedSeen() {
        if outstanding > 0 { outstanding -= 1 }
    }

    /// The fail-open: stop waiting for keys the tap never reported.
    mutating func forgiveOutstanding() { outstanding = 0 }

    /// A real (not Strike-posted) key arrived. True = it was queued and the tap must swallow it.
    mutating func offer(_ event: Event) -> Bool {
        guard isHolding else { return false }
        queue.append(event)
        return true
    }

    /// The worker is about to type the fix. False if the hold already ended (watchdog): it must not write.
    mutating func beginWriting(_ id: Int) -> Bool {
        guard phase == .holding, id == currentID else { return false }
        phase = .writing
        return true
    }

    struct Release { var sendReturn: Bool; var keys: [Event] }

    /// Ends the hold. The first caller wins; a stale id or a second caller gets nil.
    mutating func release(_ id: Int, outcome: LuskoWriterHoldOutcome) -> Release? {
        guard id == currentID, phase == .holding || phase == .writing else { return nil }
        phase = .replaying
        pendingOutcome = outcome
        let keys = queue
        queue = []
        return Release(sendReturn: outcome == .sendReturn, keys: keys)
    }

    /// The watchdog: releases only a hold that has not started writing.
    mutating func timeout(_ id: Int) -> Release? {
        guard phase == .holding else { return nil }
        return release(id, outcome: .sendReturn)
    }

    enum Drain {
        /// Keys that arrived during the replay, to post next.
        case keys([Event])
        /// Posted keys are still on their way to the tap: keep queueing.
        case wait
        /// The replay is over and the machine moved on.
        case done
    }

    mutating func drain() -> Drain {
        guard phase == .replaying else { return .done }
        if outstanding > 0 { return .wait }
        if queue.isEmpty {
            phase = pendingOutcome == .waitForSecondReturn ? .awaitingSecondReturn : .idle
            return .done
        }
        let keys = queue
        queue = []
        return .keys(keys)
    }

    /// The user pressed Return again (it passes through) or did anything else: the ask is over.
    mutating func endAwaiting() {
        if phase == .awaitingSecondReturn { phase = .idle }
    }
}

/// One thing the replay posts.
enum LuskoWriterReplayStep<Event> {
    case returnKey
    case key(Event)
}

/// The machine behind its lock, with the replay loop. Used by the tap (live) and by the tests (scripted).
final class LuskoWriterHoldController<Event> {
    private let condition = NSCondition()
    private var machine = LuskoWriterHoldMachine<Event>()
    private let failOpen: TimeInterval
    private let clock: () -> TimeInterval
    /// Lets time pass while the replay waits for the tap to see Strike's keys. Nil = block on the condition (the app). The simulated host
    /// runs its virtual clock here instead. Called with no lock held.
    var idle: ((TimeInterval) -> Void)?

    /// `failOpen`: the longest a replay waits for the tap to see the keys Strike posted (I-K).
    init(failOpen: TimeInterval = 0.1,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.failOpen = failOpen
        self.clock = clock
    }

    var phase: LuskoWriterHoldMachine<Event>.Phase { condition.withLock { machine.phase } }
    var isHolding: Bool { condition.withLock { machine.isHolding } }

    func begin() -> Int? { condition.withLock { machine.begin() } }
    func offer(_ event: Event) -> Bool { condition.withLock { machine.offer(event) } }
    func beginWriting(_ id: Int) -> Bool { condition.withLock { machine.beginWriting(id) } }
    func endAwaiting() { condition.withLock { machine.endAwaiting() } }
    /// True when a second Return is expected, and consumes the expectation.
    func consumeAwaiting() -> Bool {
        condition.withLock {
            guard machine.isAwaitingSecondReturn else { return false }
            machine.endAwaiting()
            return true
        }
    }

    /// Strike is about to post `count` key-downs (the key poster calls this before the first one).
    func noteWillPost(_ count: Int) { condition.withLock { machine.noteWillPost(count) } }

    /// The tap saw a key-down that Strike posted. Cheap: the tap thread calls it for every such key.
    func notePostedSeen() {
        condition.lock()
        machine.notePostedSeen()
        condition.broadcast()
        condition.unlock()
    }

    /// Opens a write with no Return; see `LuskoWriterHoldMachine.beginWrite`. Pair with `finishWrite`.
    func beginWrite() -> Int? { condition.withLock { machine.beginWrite() } }

    /// Ends a write opened by `beginWrite`: waits (at most the fail-open) until the tap has seen the keys the write
    /// posted, then posts the real keys queued meanwhile, in order. Idempotent for a stale id.
    func finishWrite(_ id: Int, feed: (Event) -> Void, post: (LuskoWriterReplayStep<Event>) -> Void) {
        let owns = condition.withLock { id == machine.currentID && machine.phase == .replaying }
        guard owns else { return }
        replay([], feed: feed, post: post)
    }

    /// Ends the hold and posts, in order: the Return (if it is to be sent), the keys queued during the hold, then any
    /// keys that arrive while posting or before the tap has seen them. `feed` sees each queued key just before it is posted
    /// (the shadow buffer). `afterRelease` runs once the release is won and before anything is fed or posted (the ask-first
    /// path puts the fixed line back into the shadow there). `posted` runs once the Return is posted (or at once when none
    /// is), which is where Strike's own part of the hold ends. Returns false when the hold had already ended.
    @discardableResult
    func release(_ id: Int, outcome: LuskoWriterHoldOutcome, watchdog: Bool = false,
                 afterRelease: (() -> Void)? = nil, posted: (() -> Void)? = nil,
                 feed: (Event) -> Void, post: (LuskoWriterReplayStep<Event>) -> Void) -> Bool {
        let first = condition.withLock { watchdog ? machine.timeout(id) : machine.release(id, outcome: outcome) }
        guard let first else { return false }
        afterRelease?()
        if first.sendReturn {
            noteWillPost(1)
            post(.returnKey)
        }
        posted?()
        replay(first.keys, feed: feed, post: post)
        return true
    }

    private func replay(_ first: [Event], feed: (Event) -> Void, post: (LuskoWriterReplayStep<Event>) -> Void) {
        var batch = first
        while true {
            for event in batch {
                feed(event)
                noteWillPost(1)
                post(.key(event))
            }
            // At least one drain, even with nothing queued: only an EMPTY drain moves the machine out of `replaying`.
            let deadline = clock() + failOpen
            condition.lock()
            var next: [Event]?
            while next == nil {
                switch machine.drain() {
                case .done:
                    condition.unlock()
                    return
                case .keys(let keys):
                    next = keys
                case .wait:
                    let remaining = deadline - clock()
                    if remaining <= 0 {
                        machine.forgiveOutstanding()
                    } else if let idle {
                        condition.unlock()
                        idle(remaining)
                        condition.lock()
                    } else {
                        _ = condition.wait(until: Date(timeIntervalSinceNow: remaining))
                    }
                }
            }
            condition.unlock()
            batch = next ?? []
        }
    }
}

/// An answer another thread is still working out. `wait` returns it, or `fallback` when it does not arrive in time.
/// The hold starts the pop-up question on one queue as the Return is swallowed and collects it on the worker, so the
/// window-list call overlaps the Accessibility calls instead of adding to them (I-L).
final class LuskoWriterPendingAnswer<Value> {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value: Value?

    func set(_ new: Value) {
        lock.withLock { value = new }
        semaphore.signal()
    }

    func wait(timeout: TimeInterval, fallback: Value) -> Value {
        if let ready = lock.withLock({ value }) { return ready }
        _ = semaphore.wait(timeout: .now() + timeout)
        return lock.withLock { value } ?? fallback
    }
}

/// Key-ups whose key-down Strike swallowed, counted per key code: two unreleased presses of the same key (a fast double tap
/// or a key that repeats while held) owe two swallows, not one.
struct LuskoWriterSwallowBook {
    private var owed: [Int: Int] = [:]

    mutating func swallow(_ keyCode: Int) { owed[keyCode, default: 0] += 1 }

    /// True when a key-up is owed for `keyCode` (and takes one).
    mutating func consume(_ keyCode: Int) -> Bool {
        guard let count = owed[keyCode], count > 0 else { return false }
        if count == 1 { owed[keyCode] = nil } else { owed[keyCode] = count - 1 }
        return true
    }

    var sortedPending: [Int] { owed.keys.sorted() }
}

// MARK: - latency

/// Return-hold durations, kept to show the p95 acceptance numbers (§11 WPW-5: <= 120 ms engine ready, <= 30 ms rules
/// only). Durations only, never text.
struct LuskoWriterHoldStats: Codable, Equatable {
    static let capacity = 200

    private(set) var engineMillis: [Double] = []
    private(set) var rulesMillis: [Double] = []
    /// I-L: time from Strike posting the Return to the tap seeing it, i.e. the app catching up. Reported, not gated.
    private(set) var catchUpMillis: [Double] = []
    /// The whole hold up to the Return being posted, app waits included. Reported so nothing is hidden by the split.
    private(set) var totalMillis: [Double] = []
    private(set) var holds = 0
    private(set) var fixesWritten = 0
    private(set) var passedAfterHold = 0
    private(set) var watchdogReleases = 0
    private(set) var askHolds = 0
    private(set) var writeFailures = 0

    enum Result: Equatable { case fixed, askHeld, passed, watchdog, writeFailed }

    /// `milliseconds` is STRIKE'S OWN time (Return swallowed to Return posted); `catchUpMilliseconds` is the app's backlog
    /// drain after that and is kept apart so the gate never blames Strike for it.
    mutating func record(milliseconds: Double, usedEngine: Bool, result: Result, catchUpMilliseconds: Double = 0,
                         totalMilliseconds: Double? = nil) {
        holds += 1
        catchUpMillis.append(catchUpMilliseconds)
        if catchUpMillis.count > Self.capacity { catchUpMillis.removeFirst() }
        totalMillis.append(totalMilliseconds ?? milliseconds)
        if totalMillis.count > Self.capacity { totalMillis.removeFirst() }
        switch result {
        case .fixed: fixesWritten += 1
        case .askHeld: fixesWritten += 1; askHolds += 1
        case .passed: passedAfterHold += 1
        case .watchdog: watchdogReleases += 1
        case .writeFailed: writeFailures += 1
        }
        if usedEngine {
            engineMillis.append(milliseconds)
            if engineMillis.count > Self.capacity { engineMillis.removeFirst() }
        } else {
            rulesMillis.append(milliseconds)
            if rulesMillis.count > Self.capacity { rulesMillis.removeFirst() }
        }
    }

    /// Nearest-rank 95th percentile; nil with no samples.
    static func p95(_ samples: [Double]) -> Double? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    var engineP95: Double? { Self.p95(engineMillis) }
    var rulesP95: Double? { Self.p95(rulesMillis) }
    var catchUpP95: Double? { Self.p95(catchUpMillis) }
    var totalP95: Double? { Self.p95(totalMillis) }
}

// MARK: - completion menus and predictive text (CGWindowList, no AX)

/// One on-screen window as `CGWindowListCopyWindowInfo` reports it (no AX involved).
struct LuskoWriterWindowInfo: Equatable {
    var ownerPID: Int32
    var ownerBundleID: String
    var layer: Int
    var alpha: Double
    var width: Double
    var height: Double
}

enum LuskoWriterPopupSignal {
    /// Window levels: popup menu 101 and overlay 102 up to (not including) help/tooltip 200 are menus, completion
    /// lists and autocomplete popovers. Floating palettes (3) and the menu bar (24/25) are not.
    static let menuLayers = 101..<200
    /// Layers above normal windows that the macOS text system uses for candidates and inline predictions.
    static let candidateLayers = 1..<1000

    /// Whether `bundleID` is the text input system itself: input methods, the candidate window and the inline
    /// predictive-text bar (`CursorUIViewService`).
    static func isTextInputSystem(_ bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        return lower.contains(".inputmethod.") || lower.hasPrefix("com.apple.inputmethod")
            || lower.contains("cursoruiviewservice") || lower.contains("textinputmenuagent")
            || lower.contains("kotoeri") || lower.contains("pinyin")
    }

    /// True when a pop-up that may be using the Return is on screen: a menu-level window owned by the frontmost app,
    /// or any raised window owned by the text input system. Strike's own windows never count (its HUD is one).
    static func popupOpen(windows: [LuskoWriterWindowInfo], frontPID: Int32, ownPID: Int32) -> Bool {
        windows.contains { window in
            guard window.ownerPID != ownPID, window.alpha > 0, window.width > 1, window.height > 1 else { return false }
            if window.ownerPID == frontPID, menuLayers.contains(window.layer) { return true }
            if isTextInputSystem(window.ownerBundleID), candidateLayers.contains(window.layer) { return true }
            return false
        }
    }
}
