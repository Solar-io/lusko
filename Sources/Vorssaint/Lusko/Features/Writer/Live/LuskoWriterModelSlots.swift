// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Track F glue. APP-ONLY. Two small thread-safe slots the routed engine reads from the flow's worker queues, because the objects behind them (the
// service's on-device engine, the config store) belong to the main thread. The service writes them on the main thread and reads nothing else.

import Foundation

final class LuskoWriterEngineSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LuskoWriterEngineProcessing?
    var value: LuskoWriterEngineProcessing? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// The gate's input for Strike as of the last refresh. Until the first refresh it is a closed gate, which keeps Strike on its own model and sends nothing.
final class LuskoWriterSelectionSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = LuskoAIConfig()
    var value: LuskoAIConfig { lock.withLock { stored } }

    /// Replaces the snapshot. True when it changed.
    @discardableResult
    func replace(with new: LuskoAIConfig) -> Bool {
        lock.withLock {
            guard stored != new else { return false }
            stored = new
            return true
        }
    }
}
