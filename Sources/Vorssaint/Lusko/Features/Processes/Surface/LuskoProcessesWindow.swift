// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes is a tab of System Monitor (docs/design/ia/BUILD_PLAN.md track C), so it has no window of its own.
// The window rules (sizes, frame name, clamp) still size System Monitor's window: `LuskoProcessesWindowRules`.

import AppKit

enum LuskoProcessesFeatureWindow {
    /// Opens System Monitor on its Processes tab. Safe from the panel, Settings, a `mixer://` link or the command bar.
    @MainActor
    static func open() {
        guard AppFeature.processes.isAvailable else { return }
        LuskoSystemMonitorWindow.show(tab: .processes)
    }
}
