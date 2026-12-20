// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Items a build can ship without the part they need. Cloud Mount runs the bundled
// `lusko-rclone` helper; an app built without Go has none, so its page says "Not
// available in this build." Everything that offers the item reads this one answer:
// the page's status line, its "Show in menu bar" control and the Lusko menu's
// rows. Foundation-only, so the test binary drives the shipped code.

import Foundation

enum LuskoBuildAvailability {
    static let cloudMountID = "cloudMount"

    /// Whether this build can run the item. `bundlePath` and `isExecutable` are
    /// injected so a test needs no bundle.
    static func canRun(_ itemID: String,
                       bundlePath: String = Bundle.main.bundlePath,
                       isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> Bool {
        guard itemID == cloudMountID else { return true }
        if case .missing = LuskoRcloneHelperLocation.locate(bundlePath: bundlePath, isExecutable: isExecutable) {
            return false
        }
        return true
    }

    /// This app's answer. Read once: the bundle does not change while it runs,
    /// and the menu asks on every redraw.
    static func canRunHere(_ itemID: String) -> Bool {
        itemID == cloudMountID ? cloudMountRunsHere : true
    }

    private static let cloudMountRunsHere = canRun(cloudMountID)
}

extension LuskoMenuPlacement {
    /// What the "Show in menu bar" control shows, and whether it can be changed.
    struct Control: Equatable {
        let mode: LuskoMenuPlacementMode
        let isEnabled: Bool
    }

    /// While the item cannot run, the control reads Off and is locked, because
    /// nothing of it shows anywhere. The stored choice is not touched, so it is
    /// back as it was in a build that can run it.
    static func control(stored: LuskoMenuPlacementMode, canRun: Bool) -> Control {
        canRun ? Control(mode: stored, isEnabled: true) : Control(mode: .off, isEnabled: false)
    }
}
