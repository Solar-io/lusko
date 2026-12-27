// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation

/// The scheduler's real run bookkeeping, which the Schedule screen reads. Defaults, the cleaner and notifications are
/// replaced; nothing is cleaned.
enum CleanerLastRunContract {
    final class Cleaner {
        /// The one a person's results are on; the scheduled pass must leave it alone.
        static let shared = Cleaner()
        enum Phase: Equatable { case idle, scanning, results, cleaning, done(freed: Int64, failed: Int) }
        @Published var phase = Phase.idle
        var selectedCount = 0
        var scans = 0
        var resets = 0
        var cleans: [Bool] = []
        var scheduledRecord: LuskoCleanupRecord?
        func scan(attended: Bool) { scans += 1 }
        func cleanSelected(escalate: Bool) { cleans.append(escalate) }
        func reset() { resets += 1 }
    }
    final class Preferences {
        static let standard = Preferences()
        var values: [String: Any] = [:]
        func set(_ value: Any?, forKey key: String) { values[key] = value }
    }
    class SchedulerState {
        typealias JunkCleaner = Cleaner
        typealias UserDefaults = Preferences
        var runObserver: AnyCancellable?
        var journal = LuskoCleanerJournal(folder: URL(fileURLWithPath: NSTemporaryDirectory() + "lusko-lastrun-\(UUID().uuidString)"))
        let cleaner = Cleaner()
        var retries = 0
        func schedule(at date: Date) { retries += 1 }
        func notifyIfWanted(freed: Int64, failed: Int) {}
        func scheduleNext() {}
    }
    static func run(_ suite: TestSuite) {
        let scheduler = Scheduler()
        for (freed, failed) in [(Int64(0), 3), (0, 0), (5, 1), (5, 0)] {
            scheduler.finishRun(freed: freed, failed: failed)
            let values = Preferences.standard.values
            suite.expect(values[DefaultsKey.cleanerLastAutoFreed] as? Int64 == freed
                            && values[DefaultsKey.cleanerLastAutoFailed] as? Int == failed
                            && (values[DefaultsKey.cleanerLastAutoRun] as? Double ?? 0) > 0,
                         "a scheduled run freeing \(freed) bytes and leaving \(failed) items is kept for the Schedule screen: \(values)")
        }
        // LUSKO: results held in the window neither stop a scheduled pass nor are wiped by it.
        Cleaner.shared.phase = .results
        Cleaner.shared.resets = 0
        let held = Scheduler()
        held.runAutomaticCleanup()
        suite.expect(held.cleaner.scans == 1 && held.retries == 0 && Cleaner.shared.scans == 0, "it runs on its own cleaner")
        held.finishRun(freed: 0, failed: 0)
        suite.expect(Cleaner.shared.resets == 0 && held.cleaner.resets == 1, "and resets only that one")
        Cleaner.shared.phase = .cleaning
        let waiting = Scheduler()
        waiting.runAutomaticCleanup()
        suite.expect(waiting.cleaner.scans == 0 && waiting.retries == 1, "it waits while something is being removed")
        Cleaner.shared.phase = .idle
        // LUSKO: the automatic pass removes under a record the Cleaner's Undo lists.
        let pass = Scheduler()
        defer { try? FileManager.default.removeItem(at: pass.journal.folder) }
        pass.cleanScanned(pass.cleaner)
        suite.expect(pass.cleaner.cleans == [false]
                        && pass.cleaner.scheduledRecord?.url.deletingLastPathComponent().path == pass.journal.folder.path,
                     "an automatic pass is recorded for Undo")
    }
}
