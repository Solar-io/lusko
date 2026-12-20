// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §3: the memory header. PURE and TEST-LINKED.
//
// Built on upstream's `MetricFormat` formulas so the numbers are the ones the menu panel and Activity Monitor
// show. It deliberately has no "unexplained" line: a footprint counts compressed pages at full size, so the
// sum over processes can exceed App memory and a subtraction would mislead. The lines sit side by side.

import Foundation

struct LuskoMemoryLedger: Equatable, Sendable {
    let totalBytes: UInt64
    /// Activity Monitor's Memory Used: App + Wired + Compressed.
    let usedBytes: UInt64
    let appBytes: UInt64
    /// Kernel, drivers and GPU memory: held by no process, and not freed by quitting apps.
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    /// Memory the chip sets aside for memory tagging. Activity Monitor counts it in Memory Used, so the split must too,
    /// or App + Wired + Compressed falls short of the headline by this much (4.3 GB on a 128 GB M-series Mac).
    let tagStorageBytes: UInt64
    /// File cache: not counted as used, and given back on demand.
    let cachedBytes: UInt64
    let swapUsedBytes: UInt64?

    /// The lines that add up to `usedBytes`. Equal to it unless the total was clamped to the installed memory.
    var splitSumBytes: UInt64 { appBytes &+ wiredBytes &+ compressedBytes &+ tagStorageBytes }

    /// The lower bound of the App and Compressed memory that no process footprint includes: GPU and shared buffers,
    /// system-owned memory, and pages apps released that macOS has not reclaimed. A footprint counts a process's
    /// compressed pages and its graphics memory, so this is App + Compressed minus the process total, never negative,
    /// and it understates what is unowned by whatever graphics memory the footprints already hold. Under a gigabyte
    /// it is rounding and is reported as zero.
    func heldByNoProcess(processFootprint: UInt64, minimum: UInt64 = 1 << 30) -> UInt64 {
        let owned = appBytes &+ compressedBytes
        guard owned > processFootprint else { return 0 }
        let gap = owned - processFootprint
        return gap >= minimum ? gap : 0
    }

    var usedFraction: Double { totalBytes > 0 ? min(1, Double(usedBytes) / Double(totalBytes)) : 0 }

    static func make(stats: VMStatisticsSnapshot, totalBytes: UInt64, pageSize: UInt64,
                     swapUsedBytes: UInt64?) -> LuskoMemoryLedger {
        let tagStorage = VMStatisticsDecoder.validatedTagStoragePages(stats.tagStoragePages,
                                                                      totalBytes: totalBytes, pageSize: pageSize)
        let app = MetricFormat.appMemory(totalBytes: totalBytes, pageSize: pageSize,
                                         internalPages: stats.internalPages, purgeablePages: stats.purgeablePages)
        let used = MetricFormat.memoryUsed(totalBytes: totalBytes, appBytes: app, pageSize: pageSize,
                                           wiredPages: stats.wiredPages, compressorPages: stats.compressorPages,
                                           tagStoragePages: tagStorage)
        let wired = min(stats.wiredPages.multipliedReportingOverflow(by: pageSize).partialValue, totalBytes)
        let compressed = MetricFormat.compressedMemory(totalBytes: totalBytes, pageSize: pageSize,
                                                       compressorPages: stats.compressorPages)
        let cached = MetricFormat.cachedFiles(totalBytes: totalBytes, pageSize: pageSize,
                                              fileBackedPages: stats.externalPages)
        let tag = min(tagStorage.multipliedReportingOverflow(by: pageSize).partialValue, totalBytes)
        return LuskoMemoryLedger(totalBytes: totalBytes, usedBytes: used, appBytes: app, wiredBytes: wired,
                                 compressedBytes: compressed, tagStorageBytes: tag, cachedBytes: cached,
                                 swapUsedBytes: swapUsedBytes)
    }
}

/// The footprints in one sample, summed, with how much of the list could not be read.
struct LuskoProcessTotals: Equatable, Sendable {
    let footprintBytes: UInt64
    let processCount: Int
    let unreadableCount: Int
    let approximateCount: Int

    init(_ facts: [LuskoProcessFacts]) {
        footprintBytes = facts.reduce(0) { $0 &+ ($1.footprintBytes ?? 0) }
        processCount = facts.count
        unreadableCount = facts.filter { $0.footprintBytes == nil }.count
        approximateCount = facts.filter(\.footprintIsApproximate).count
    }
}
