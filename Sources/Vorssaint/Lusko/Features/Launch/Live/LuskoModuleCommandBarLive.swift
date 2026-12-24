// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// App side of the Command Bar's "Open <module>" rows. APP-ONLY. The decisions are
// `LuskoModuleCommandBar`; this wires them to the live open doors.

import AppKit

@MainActor
enum LuskoModuleCommandBarLive {
    static func entries() -> [CommandBarEntry] {
        meetingRows() + LuskoModuleCommandBar.rows(
            language: L10n.shared.language,
            canOpenApp: { LuskoAppLaunch.canOpen($0) },
            opening: { LuskoAppLaunch.opening(for: $0) },
            isToolAvailable: { LuskoOpenController.availability($0) }
        ).map { row in
            CommandBarEntry(
                id: row.id, title: row.title, subtitle: row.subtitle, keywords: row.keywords,
                icon: .symbol(row.symbolName),
                run: { _ in
                    // The bar closes first, so the window or overlay lands in front of it.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        MainActor.assumeIsolated { LuskoModuleCommandBarLive.perform(row.route) }
                    }
                })
        }
    }

    /// Meeting Notes has no window to open: its row starts a recording, or stops the running one.
    private static func meetingRows() -> [CommandBarEntry] {
        guard AppFeature.meetingNotes.isAvailable else { return [] }
        let words = LuskoMeetingStrings.current
        let recording = LuskoMeetingService.shared.isRecording
        return [CommandBarEntry(
            id: "action.meetingNotes.toggle", title: recording ? words.commandStop : words.commandStart, subtitle: words.title,
            keywords: "\(LuskoMeetingStrings.en.commandStart) \(LuskoMeetingStrings.en.commandStop) meeting notes record call",
            icon: .symbol(recording ? "stop.circle" : "record.circle"),
            run: { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    MainActor.assumeIsolated { LuskoMeetingService.shared.toggle() }
                }
            })]
    }

    static func perform(_ route: LuskoModuleCommandBar.Route) {
        LuskoModuleCommandBar.perform(
            route,
            openApp: { LuskoAppLaunch.open($0) },
            openTool: { id in
                if let address = LuskoModuleAddress(kind: .tool, id: id) {
                    LuskoOpenController.shared.open(address)
                }
            })
    }
}
