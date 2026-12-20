// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module: per-process GPU share. PURE and TEST-LINKED; the IORegistry read is `Live/LuskoGPUReader`.
//
// WHERE IT COMES FROM (measured on macOS 27.2, Apple Silicon, no root): every process that opens the GPU holds
// a user client under the `IOAccelerator` service. Each client carries
//   "IOUserClientCreator" = "pid 175, WindowServer"
//   "AppUsage" = ({"API"="Metal","accumulatedGPUTime"=1751475543958,...}, ...)
// where `accumulatedGPUTime` is nanoseconds of GPU work the client has submitted since it was created. It is
// readable for every user's processes. It is a running total, so a percentage needs two readings: the delta of
// the total over the wall-clock time between them (what Activity Monitor's GPU % column is).
//
// LIMITS: only processes holding a client appear (anything else is 0.0, which is true); a client's counter
// vanishes when it closes, so a drop is read as "no data" for that interval, never as negative work.

import Foundation

enum LuskoGPUUsage {
    /// pid -> total accumulated GPU nanoseconds across all of its clients.
    typealias Totals = [Int32: UInt64]

    /// "pid 175, WindowServer" -> 175. Nil for anything else.
    static func pid(fromCreator creator: String) -> Int32? {
        let parts = creator.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "pid" else { return nil }
        let digits = parts[1].hasSuffix(",") ? parts[1].dropLast() : parts[1]
        return Int32(digits)
    }

    /// Adds one client's `AppUsage` array to the running per-pid totals. Entries without a number are skipped.
    static func add(creator: String, appUsage: [[String: Any]], to totals: inout Totals) {
        guard let pid = pid(fromCreator: creator) else { return }
        var sum: UInt64 = 0
        for entry in appUsage {
            if let value = entry["accumulatedGPUTime"] as? NSNumber, value.int64Value >= 0 { sum &+= value.uint64Value }
        }
        totals[pid, default: 0] &+= sum
    }

    /// Percent of the GPU's wall-clock time each process used between two readings, 0...100.
    /// A pid missing from `previous` (new client) or whose total went down (a client closed) has no usable delta
    /// and is left out, so the caller shows nothing rather than an invented figure.
    static func percentages(previous: Totals, current: Totals, elapsedSeconds: Double) -> [Int32: Double] {
        guard elapsedSeconds > 0 else { return [:] }
        var result: [Int32: Double] = [:]
        for (pid, now) in current {
            guard let before = previous[pid], now >= before else { continue }
            let busy = Double(now - before) / (elapsedSeconds * 1_000_000_000) * 100
            result[pid] = min(100, max(0, busy))
        }
        return result
    }
}
