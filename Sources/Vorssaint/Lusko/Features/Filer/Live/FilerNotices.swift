// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's notifications (docs/lusko/WPN-FILER-REBUILD.md Slice 6). APP-ONLY. Counts only: `FilerNoticeTally` takes integers, so a name cannot get in. What happens in a burst is said once,
// after a quiet moment, and not at all while the Filer window is in front, where the same thing is on screen. The setting is Organizer's own notify key, which Filer took over.

import AppKit
import Foundation

@MainActor
final class FilerNotices {
    static let shared = FilerNotices()

    private var tally = FilerNoticeTally()
    private var waiting: Task<Void, Never>?

    private var enabled: Bool { UserDefaults.standard.object(forKey: LuskoOrganizerDefaults.notifyKey) as? Bool ?? true }
    /// The Filer window is in front, a sheet on it counting as the window.
    private var looking: Bool { NSApp.isActive && (NSApp.keyWindow is FilerWindow || NSApp.keyWindow?.sheetParent is FilerWindow) }

    func note(filed: Int = 0, waiting count: Int = 0, stopped: Int = 0, notes: Int = 0) {
        guard enabled else { return }
        tally.add(filed: filed, waiting: count, stopped: stopped, notes: notes)
        guard !tally.isEmpty else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(FilerNoticeTally.settleSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.say()
        }
    }

    private func say() {
        defer { tally = FilerNoticeTally() }
        guard enabled, !looking, let body = tally.body else { return }
        LuskoRuleLiveEffects().notify(title: FilerStrings.windowTitle, message: body)
        FilerDevTiming.mark("notice: \(body)")
    }
}
