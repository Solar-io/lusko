// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The Command Bar entries (owner decision Q5, 2026-10-11). APP-ONLY.
// "Turn on/off Float" already exists for free: upstream generates a toggle row
// for every feature with exactly one enable key. This adds the two actions the
// toggle cannot be: pick a window, and close every float.

import AppKit

@MainActor
enum LuskoFloatCommandBar {
    static func entries() -> [CommandBarEntry] {
        let service = LuskoFloatService.shared
        guard service.isActive else { return [] }
        var rows: [CommandBarEntry] = [
            CommandBarEntry(
                id: "action.float.pick",
                title: LuskoFloatStrings.pickWindow,
                subtitle: LuskoFloatStrings.title,
                keywords: "float pin window always on top",
                icon: .symbol("pip"),
                trouble: LuskoFloatProbe.screenRecordingGranted ? nil : .needsPermission,
                run: { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        LuskoFloatPickerWindow.show()
                    }
                }),
        ]
        if !service.records.isEmpty {
            rows.append(CommandBarEntry(
                id: "action.float.closeAll",
                title: LuskoFloatStrings.closeAll,
                subtitle: LuskoFloatStrings.title,
                keywords: "float unpin",
                icon: .symbol("pip.exit"),
                run: { _ in LuskoFloatService.shared.closeAll() }))
        }
        return rows
    }
}
