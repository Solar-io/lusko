// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2). PURE and TEST-LINKED: Foundation only; the AX layer, the key poster, the
// release and the clock arrive as protocols and closures, so the unit tests run the SAME code the live flow runs.
//
// One held Return, start to finish:
//   composing? --> plan on the shadow line --> pass | fix
//   fix --> verified key-plan write (refused if the watchdog already delivered the Return)
//        --> sent:  at once   -> release the Return                  (ending / capital fixes, or "Never ask")
//                   ask-first -> store the undo record, release WITHOUT the Return, restore the fixed line
//        --> not sent (no change, mismatch, timeout, keys rejected) -> release the Return unchanged
// Every branch ends in exactly one release; the one that loses to the watchdog returns nil and reports nothing.

import Foundation

/// A Return the tap swallowed: all the flow needs to decide and to replay it.
struct LuskoWriterHeldReturn {
    let id: Int
    let bundleID: String
    let pid: Int32
    let text: String
    let facts: LuskoWriterReturnPolicy.Facts
    let mode: LuskoWriterMode
    let settings: LuskoWriterSettings
    let keyCode: Int
    let flags: UInt64
    /// `systemUptime` when the Return was swallowed: the hold's clock starts here.
    let started: TimeInterval
}

struct LuskoWriterHoldReport: Equatable {
    enum Note: Equatable { case none, askHeld(line: String), fixedAndSent(line: String) }
    var result: LuskoWriterHoldStats.Result
    var usedEngine: Bool
    var note: Note
    /// WPW-8: the words the fix changed, as typed, for the panel's "Add to dictionary" (empty when nothing was changed).
    var changedWords: [String] = []
    /// The line as typed, before the fix, for the panel's before/after (memory only).
    var original = ""
    /// I-L: seconds this hold spent waiting on the other app (Accessibility calls answered by its main thread, and the polls
    /// while its field caught up to the keys). Strike's own time is the hold minus this.
    var appWaitSeconds: TimeInterval = 0
}

struct LuskoWriterHoldRunner {
    let writer: LuskoWriterWriter
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var cap: TimeInterval = 0.25

    /// `release(outcome, restoreShadow)` must deliver per `LuskoWriterHoldController.release` and return whether this
    /// call won (false = the watchdog already did). Returns nil when this run lost the release.
    ///
    /// `popupOpen` answers whether a completion menu or predictive-text pop-up is on screen. It is asked HERE, on the worker,
    /// never on the tap thread (I-L): a window-list call on the tap held every Return for its duration.
    func run(_ held: LuskoWriterHeldReturn, env: LuskoWriterFlowEnvironment,
             popupOpen: () -> Bool = { false },
             beginWriting: @escaping (Int) -> Bool,
             release: (LuskoWriterHoldOutcome, String?) -> Bool,
             storeUndo: (LuskoWriterUndoRecord) -> Void,
             clearUndo: () -> Void) -> LuskoWriterHoldReport? {
        LuskoWriterAX.resetAppWait()
        var report = steps(held, env: env, popupOpen: popupOpen, beginWriting: beginWriting, release: release,
                           storeUndo: storeUndo, clearUndo: clearUndo)
        report?.appWaitSeconds = LuskoWriterAX.takeAppWait()
        return report
    }

    private func steps(_ held: LuskoWriterHeldReturn, env: LuskoWriterFlowEnvironment,
                       popupOpen: () -> Bool,
                       beginWriting: @escaping (Int) -> Bool,
                       release: (LuskoWriterHoldOutcome, String?) -> Bool,
                       storeUndo: (LuskoWriterUndoRecord) -> Void,
                       clearUndo: () -> Void) -> LuskoWriterHoldReport? {
        let remaining = max(0.02, cap - (now() - held.started) - 0.03)

        // A pop-up that may be using the Return (a completion menu, a candidate bar) owns it (§5.6).
        if popupOpen() {
            return release(.sendReturn, nil) ? LuskoWriterHoldReport(result: .passed, usedEngine: false, note: .none) : nil
        }

        // An input method composing text owns the Return (§5.6); AX may know even when the input source does not. The same
        // pass names the focused element, which the verified write below reuses (I-L: four AX calls per hold, not six).
        let pass = writer.beginPass(pid: held.pid, budget: min(0.05, remaining))
        if pass?.composing == true {
            return release(.sendReturn, nil) ? LuskoWriterHoldReport(result: .passed, usedEngine: false, note: .none) : nil
        }

        let plan = LuskoWriterReturnPlanner.plan(
            text: held.text, facts: held.facts, mode: held.mode, settings: held.settings, env: env,
            axVerifiesBuffer: {
                writer.axVerifiesBuffer(bundleID: held.bundleID, pid: held.pid, shadowText: held.text, budget: min(0.1, remaining), pass: pass)
            })

        guard case .fix(let fix) = plan else {
            return release(.sendReturn, nil) ? LuskoWriterHoldReport(result: .passed, usedEngine: env.engineReady, note: .none) : nil
        }

        let outcome = writer.writeKeyPlan(
            bundleID: held.bundleID, pid: held.pid, shadowText: fix.original, fixedText: fix.fixed,
            budget: min(LuskoWriterDeadline.returnPath, remaining), beforeSend: { beginWriting(held.id) }, pass: pass)

        guard case .sent = outcome else {
            // Nothing was typed (no change, mismatch, timeout, refusal) or the keys were rejected: the message goes out
            // exactly as the user wrote it.
            let result: LuskoWriterHoldStats.Result = outcome == .noChange ? .passed : .writeFailed
            return release(.sendReturn, nil) ? LuskoWriterHoldReport(result: result, usedEngine: fix.usedEngine, note: .none) : nil
        }

        if fix.hold {
            // Ask-first: the record exists BEFORE the release so keys typed during the hold count against it.
            storeUndo(LuskoWriterUndoRecord(
                pid: held.pid, bundleID: held.bundleID, method: .keyPlan, before: fix.original, after: fix.fixed,
                anchor: fix.fixed.utf16.count, at: now(), changedWords: fix.edits.filter { $0.kind.changesWords }.map(\.old)))
            guard release(.waitForSecondReturn, fix.fixed) else { clearUndo(); return nil }
            return LuskoWriterHoldReport(result: .askHeld, usedEngine: fix.usedEngine, note: .askHeld(line: fix.fixed),
                                         changedWords: fix.edits.filter { $0.kind.changesWords }.map(\.old), original: fix.original)
        }
        guard release(.sendReturn, nil) else { return nil }
        return LuskoWriterHoldReport(result: .fixed, usedEngine: fix.usedEngine, note: .fixedAndSent(line: fix.fixed),
                                     changedWords: fix.edits.filter { $0.kind.changesWords }.map(\.old), original: fix.original)
    }
}
