// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §6.1): what a copied code puts on the pasteboard, and when it is taken back.
// TEST-LINKED, Foundation only: the Live copier (`Live/LuskoOTPCopier.swift`) supplies the real board.

import Foundation

/// What to write for one copied code. A code is public text for whoever pastes it, but it must not be recorded:
/// `ConcealedType` and `TransientType` are the marks every clipboard history honors, and the item stays on this Mac
/// (no Universal Clipboard).
struct LuskoOTPPasteboardPlan: Equatable {
    static let stringType = "public.utf8-plain-text"
    static let concealedType = "org.nspasteboard.ConcealedType"
    static let transientType = "org.nspasteboard.TransientType"

    /// The code, as text.
    let code: String
    /// Types written with empty data, as marks.
    let marks: [String]
    /// `prepareForNewContents(with: .currentHostOnly)`.
    let currentHostOnly: Bool

    /// Every type the item carries, text first.
    var types: [String] { [LuskoOTPPasteboardPlan.stringType] + marks }

    /// The copied text never has the display's space in it.
    static func forCode(_ code: String) -> LuskoOTPPasteboardPlan {
        LuskoOTPPasteboardPlan(code: code.filter { !$0.isWhitespace },
                               marks: [concealedType, transientType],
                               currentHostOnly: true)
    }
}

enum LuskoOTPClearPolicy {
    /// How long a copied code stays on the pasteboard.
    static let clearAfter: TimeInterval = 30

    /// Whether the pasteboard still holds what we put there.
    static func isStillOurs(ourChangeCount: Int, currentChangeCount: Int) -> Bool {
        ourChangeCount == currentChangeCount
    }

    /// Clear only our own copy, and only once it has been there for 30 s.
    static func shouldClear(ourChangeCount: Int, currentChangeCount: Int, elapsed: TimeInterval) -> Bool {
        isStillOurs(ourChangeCount: ourChangeCount, currentChangeCount: currentChangeCount) && elapsed >= clearAfter
    }
}

/// The pasteboard as the copy engine sees it: one real implementation in the app, one fake in the tests.
protocol LuskoOTPBoard: AnyObject {
    /// Writes the plan and returns the change count that results.
    func write(_ plan: LuskoOTPPasteboardPlan) -> Int
    func currentChangeCount() -> Int
    func clear()
}

/// Remembers the one copy we made and takes it back. Single-threaded: use it from one queue.
final class LuskoOTPCopyEngine {
    private let board: LuskoOTPBoard
    private var ours: (changeCount: Int, at: Date)?

    init(board: LuskoOTPBoard) { self.board = board }

    var hasPendingCopy: Bool { ours != nil }

    func copy(code: String, now: Date) {
        let plan = LuskoOTPPasteboardPlan.forCode(code)
        ours = (board.write(plan), now)
    }

    /// Called when the 30 s are up (and harmlessly at any other time). Clears our copy once it has aged enough, and
    /// forgets it either way when the pasteboard has moved on.
    func expire(now: Date) {
        guard let ours else { return }
        let current = board.currentChangeCount()
        guard LuskoOTPClearPolicy.isStillOurs(ourChangeCount: ours.changeCount, currentChangeCount: current) else {
            self.ours = nil
            return
        }
        if LuskoOTPClearPolicy.shouldClear(ourChangeCount: ours.changeCount, currentChangeCount: current,
                                           elapsed: now.timeIntervalSince(ours.at)) {
            board.clear()
            self.ours = nil
        }
    }

    /// Relock, module off, app quit: clear the copy now if it is still ours, whatever its age.
    func clearIfOurs() {
        guard let ours else { return }
        self.ours = nil
        guard LuskoOTPClearPolicy.isStillOurs(ourChangeCount: ours.changeCount,
                                              currentChangeCount: board.currentChangeCount()) else { return }
        board.clear()
    }
}
