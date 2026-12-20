// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Keeps upstream's two cloud-share preferences off for good. See
// `LuskoBuild.cloudShareDisabled`. Reuses `LuskoShareGate`, which switches both
// off now and again whenever anything (a settings import, a reset) turns one
// back on; its "remember the old value" store is a throwaway here because
// nothing is ever released.

import Foundation

private final class LuskoDiscardingShareGateStore: LuskoShareGateStore {
    private var memory: LuskoShareGateMemory?
    func load() -> LuskoShareGateMemory? { memory }
    func save(_ memory: LuskoShareGateMemory?) -> Bool { self.memory = memory; return true }
}

enum LuskoCloudShare {
    private static var gate: LuskoShareGate?

    static func start() {
        guard LuskoBuild.cloudShareDisabled, gate == nil else { return }
        let gate = LuskoShareGate(store: LuskoDiscardingShareGateStore())
        gate.setActive(true)
        self.gate = gate
    }
}
