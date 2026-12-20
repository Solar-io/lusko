// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module: reads per-process GPU time from the IORegistry. APP-ONLY. No root, no entitlement: the
// `IOAccelerator` clients and their `AppUsage` are world-readable (see `LuskoGPUUsage` for what they hold).
// Cost is a walk over a few dozen registry entries, well under a millisecond each.

import Foundation
import IOKit

enum LuskoGPUReader {
    struct Reading {
        let totals: LuskoGPUUsage.Totals
        /// "Device Utilization %" from the accelerator's PerformanceStatistics: how busy the GPU is overall.
        let deviceUtilization: Int?
    }

    /// Nil when the machine has no accelerator (or the registry could not be walked).
    static func read() -> Reading? {
        guard let matching = IOServiceMatching("IOAccelerator") else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var totals: LuskoGPUUsage.Totals = [:]
        var utilization: Int?
        var sawAccelerator = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            sawAccelerator = true
            if let stats = property(service, "PerformanceStatistics") as? [String: Any],
               let busy = (stats["Device Utilization %"] as? NSNumber)?.intValue {
                utilization = max(utilization ?? 0, busy)
            }
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                                &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard let creator = property(child, "IOUserClientCreator") as? String,
                      let usage = property(child, "AppUsage") as? [[String: Any]] else { continue }
                LuskoGPUUsage.add(creator: creator, appUsage: usage, to: &totals)
            }
        }
        return sawAccelerator ? Reading(totals: totals, deviceUtilization: utilization) : nil
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
