// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §6.1): the real pasteboard behind `LuskoOTPCopyEngine`. APP-ONLY. Every access goes
// through upstream's single pasteboard lane (`GeneralPasteboardAccess`), off the main thread, with a deadline, so
// an app that stops answering the pasteboard cannot freeze Lusko. The 30 s clear, and the clear on relock and on
// quit, only ever take back the copy this engine made (`changeCount` still ours).

import AppKit
import Foundation

/// The general pasteboard, reached on the lane. Calls block the caller for at most `deadline`; a call that misses it
/// reports nothing, which the engine reads as "not ours" and leaves the pasteboard alone.
final class LuskoOTPGeneralBoard: LuskoOTPBoard {
    private let deadline: TimeInterval
    init(deadline: TimeInterval = 1.0) { self.deadline = deadline }

    private final class Box<T> {
        var value: T?
        let done = DispatchSemaphore(value: 0)
    }

    private func onLane<T>(_ work: @escaping () -> T) -> T? {
        let box = Box<T>()
        GeneralPasteboardAccess.shared.async {
            box.value = work()
            box.done.signal()
        }
        return box.done.wait(timeout: .now() + deadline) == .success ? box.value : nil
    }

    func write(_ plan: LuskoOTPPasteboardPlan) -> Int {
        onLane { () -> Int in
            NSPasteboard.general.writeOTPPlan(plan)
        } ?? -1
    }

    func currentChangeCount() -> Int {
        // -2 never equals a count we hold, so a missed deadline means "not ours".
        onLane { NSPasteboard.general.changeCount } ?? -2
    }

    func clear() {
        _ = onLane { NSPasteboard.general.clearContents() }
    }
}

/// Copies codes and takes them back. One instance, used from the main thread.
@MainActor
final class LuskoOTPCopier {
    private let engine: LuskoOTPCopyEngine
    private var terminateObserver: NSObjectProtocol?

    init(board: LuskoOTPBoard = LuskoOTPGeneralBoard()) {
        engine = LuskoOTPCopyEngine(board: board)
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.engine.clearIfOurs() }
        }
    }

    deinit {
        if let terminateObserver { NotificationCenter.default.removeObserver(terminateObserver) }
    }

    /// Puts `code` on the pasteboard, marked concealed and transient and kept on this Mac, and clears it 30 s later
    /// if it is still there and still ours.
    func copy(code: String) {
        engine.copy(code: code, now: Date())
        scheduleClear(after: LuskoOTPClearPolicy.clearAfter)
    }

    /// Relock, module off, quit.
    func clearIfOurs() { engine.clearIfOurs() }

    private func scheduleClear(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.engine.expire(now: Date())
            // The wall clock and the timer can disagree by a few milliseconds: if the copy has not aged 30 s yet, look again.
            if self.engine.hasPendingCopy { self.scheduleClear(after: 1) }
        }
    }
}
