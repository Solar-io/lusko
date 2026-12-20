// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. The walk behind "Reset crop" (matrix row E1,
// docs/lusko/WPG-SHOTTR.md section 22).
//
// TEST-LINKED and PURE. The editor keeps its undo history private, so the only
// way to get back to the uncropped picture without editing upstream is to undo
// until the picture is the original one. This is that loop, with its two safety
// rules, each pinned by a test:
//
//   * it gives up after `limit` steps, so a history that never reaches the target
//     cannot spin;
//   * if the target is NOT reached, every step it took is redone, so a failed
//     reset leaves the document exactly as it found it.

import Foundation

enum LuskoUndoWalk {
    struct Result: Equatable, Sendable {
        /// The target was reached; the document stays at it.
        var reached: Bool
        /// Undo steps left applied (0 when not reached).
        var steps: Int
    }

    static func walk(limit: Int = 200,
                     isAtTarget: () -> Bool,
                     canUndo: () -> Bool,
                     canRedo: () -> Bool,
                     undo: () -> Void,
                     redo: () -> Void) -> Result {
        if isAtTarget() { return Result(reached: true, steps: 0) }
        var taken = 0
        while taken < limit, canUndo() {
            undo()
            taken += 1
            if isAtTarget() { return Result(reached: true, steps: taken) }
        }
        // Not reached: put everything back.
        var redone = 0
        while redone < taken, canRedo() {
            redo()
            redone += 1
        }
        return Result(reached: false, steps: 0)
    }
}
