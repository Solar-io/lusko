// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §8: which processes a confirmed kill may actually touch. PURE and TEST-LINKED.
//
// The window confirms a kill from a row that may be seconds old. Between the row and the signal a pid can be
// reused, so every target is checked against the process that holds the pid NOW: same pid and same start
// time, or it is dropped. Protected processes (launchd, WindowServer, Lusko itself) are dropped too. The live
// layer signals only what survives this plan.

import Foundation

struct LuskoKillTarget: Equatable, Sendable {
    let identity: LuskoProcessIdentity
    let name: String
    let uid: UInt32
}

struct LuskoKillPlan: Equatable, Sendable {
    var targets: [LuskoKillTarget]
    /// Rows whose pid now belongs to a different process, or to none.
    var stale: Int
    var protected: Int

    /// - Parameters:
    ///   - currentStart: the start time (microseconds) of the process that holds a pid right now, nil if none.
    ///   - isProtected: the shared protected list (`KillProcessService.isProtected`).
    static func make(for members: [LuskoProcessMember],
                     currentStart: (Int32) -> UInt64?,
                     isProtected: (LuskoProcessFacts) -> Bool) -> LuskoKillPlan {
        var plan = LuskoKillPlan(targets: [], stale: 0, protected: 0)
        for member in members {
            let facts = member.facts
            if isProtected(facts) {
                plan.protected += 1
            } else if currentStart(facts.pid) != facts.identity.startMicros {
                plan.stale += 1
            } else {
                plan.targets.append(LuskoKillTarget(identity: facts.identity, name: facts.name, uid: facts.uid))
            }
        }
        return plan
    }
}
