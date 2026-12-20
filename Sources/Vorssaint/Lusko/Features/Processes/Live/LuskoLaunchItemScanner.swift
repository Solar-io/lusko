// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, phase 1: reads the LaunchAgents and LaunchDaemons folders for the "installed launch items"
// list. APP-ONLY. READ-ONLY: it opens plists and checks that files exist, and changes nothing.

import AppKit
import Foundation

enum LuskoLaunchItemScanner {
    static var folders: [(path: String, scope: LuskoLaunchItem.Scope)] {
        [(NSHomeDirectory() + "/Library/LaunchAgents", .yourAgents),
         ("/Library/LaunchAgents", .allUsersAgents),
         ("/Library/LaunchDaemons", .allUsersDaemons)]
    }

    /// - Parameter loaded: label -> pid for every job launchd lists (nil pid: loaded but idle).
    static func scan(loaded: [String: Int32?]) -> [LuskoLaunchItem] {
        let manager = FileManager.default
        var items: [LuskoLaunchItem] = []
        for (folder, scope) in folders {
            guard let names = try? manager.contentsOfDirectory(atPath: folder) else { continue }
            for name in names.sorted() where name.hasSuffix(".plist") && !name.hasPrefix(".") {
                let path = folder + "/" + name
                guard let data = manager.contents(atPath: path),
                      let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                      let plist = object as? [String: Any] else { continue }
                if let item = LuskoLaunchItems.item(plist: plist, path: path, scope: scope, loadedPIDs: loaded,
                                                    appForBundleID: appName(forBundleID:),
                                                    fileExists: { manager.fileExists(atPath: $0) }) {
                    items.append(item)
                }
            }
        }
        let disabled = LuskoLaunchItemPlanner.disabledLabels(
            from: Shell.run(LuskoLaunchItemPlanner.launchctl, ["print-disabled", "gui/\(getuid())"]).output)
        for index in items.indices where disabled.contains(items[index].label) { items[index].launchdDisabled = true }
        return LuskoLaunchItems.ordered(items)
    }

    private static func appName(forBundleID id: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return url.deletingPathExtension().lastPathComponent
    }
}
