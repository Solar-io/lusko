// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, phase 2: runs a `LuskoLaunchItemPlan` (the pure planner decides what is allowed). APP-ONLY.
// It adds one check the planner cannot make: the file's folder, with symlinks resolved, must still be the
// user's real ~/Library/LaunchAgents. Removal moves the file to the Trash and never deletes it.

import Foundation

enum LuskoLaunchItemActions {
    /// The plan for one row, or the reason there is none. The window uses this to decide which buttons to show.
    static func plan(_ action: LuskoLaunchItemAction, for item: LuskoLaunchItem) -> Result<LuskoLaunchItemPlan, LuskoLaunchItemRefusal> {
        LuskoLaunchItemPlanner.plan(action, item: item, uid: getuid(), home: NSHomeDirectory())
    }

    /// Runs the plan off the main thread. `completion` gets the error text, or nil on success, on the main queue.
    static func run(_ plan: LuskoLaunchItemPlan, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let error = LuskoLaunchItemPlanner.execute(plan, run: { command in
                Shell.run(command.executable, command.arguments)
            }, trash: trash)
            DispatchQueue.main.async { completion(error) }
        }
    }

    private static func trash(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        let folder = URL(fileURLWithPath: LuskoLaunchItemPlanner.userAgentsFolder(home: NSHomeDirectory())).resolvingSymlinksInPath()
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.path else {
            return "The job file is not inside your LaunchAgents folder, so it was left alone."
        }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return nil
        } catch {
            return "The job was stopped, but its file could not be moved to the Trash: \(error.localizedDescription)"
        }
    }
}
