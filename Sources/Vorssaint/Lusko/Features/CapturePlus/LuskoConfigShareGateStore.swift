// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. Where the share gate keeps its memory: `config.json`, under
// `capturePlus.shareGate` (docs/lusko/WPG-SHOTTR.md §6 U6).
//
// TEST-LINKED. `save` returns true only when the write reached disk, because
// the gate must not switch a preference off until the value it is about to
// overwrite is safe.

import Foundation

struct LuskoConfigShareGateStore: LuskoShareGateStore {
    var store: LuskoConfigStore = .shared

    func load() -> LuskoShareGateMemory? {
        LuskoCapturePlusConfig(document: store.document).shareGate
    }

    func save(_ memory: LuskoShareGateMemory?) -> Bool {
        store.mutate { document in
            var config = LuskoCapturePlusConfig(document: document)
            config.shareGate = memory
            config.store(into: &document)
        }
        switch store.saveNow() {
        case .written, .unchanged: return true
        case .blocked, .conflict, .failed: return false
        }
    }
}
