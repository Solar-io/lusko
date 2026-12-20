// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §13.3 phase F). One run of the clipboard AI, from the command line: `Vorssaint --config-validate
// --clip-ai-run`. It opens the store at the real path, builds the batch exactly as the app does (`LuskoClipAIGateSetup.batch`, so the same gate, the same
// config.json and the same two switches), runs it once and returns ONE line of counts and codes: never a preview, a name, a reason or a provider's words.
// With either switch off the gate refuses, nothing is read from the store and nothing is sent, and the line says `blocked=yes`. It reads no pasteboard.
// APP-ONLY: it is reached from `LuskoConfigValidate`, which the test binary does not link.

import Foundation

enum LuskoClipAIRun {
    private final class Box: @unchecked Sendable { var outcome = LuskoClipAIOutcome() }

    static func line() -> String {
        guard let store = try? LuskoClipStore(directory: LuskoClipPaths.live.directory) else { return "clip-ai-run: store=unavailable" }
        defer { store.close() }
        let batch = LuskoClipAIGateSetup.batch(store: store)
        let box = Box()
        let finished = DispatchSemaphore(value: 0)
        Task.detached {
            box.outcome = await batch.run()
            finished.signal()
        }
        // The run may hop to the main actor (Strike's engine lives there), so the main thread keeps turning its run loop while it waits.
        while finished.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        let outcome = box.outcome
        let excluded = outcome.excluded.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        return "clip-ai-run: blocked=\(outcome.blocked != nil ? "yes" : "no") requests=\(outcome.requests) sent=\(outcome.sent) proposed=\(outcome.proposed) "
            + "filed=\(outcome.filed) none=\(outcome.noSuggestion) excluded=\(excluded.isEmpty ? "-" : excluded) failure=\(outcome.failure != nil ? "yes" : "no") "
            + "paused=\(outcome.paused ? "yes" : "no") capReached=\(outcome.capReached ? "yes" : "no")"
            + (outcome.failure.map { " reason=\"\($0)\"" } ?? "") + (outcome.blocked.map { " blocked-reason=\"\($0)\"" } ?? "")
    }
}
