// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, phase 2 (2026-11-21): disable, enable and remove a launch item. PURE and TEST-LINKED.
//
// This decides WHAT may be run and nothing else; `Live/LuskoLaunchItemActions.swift` runs it. Every guard lives
// here so a test can remove one and watch it fail:
//   * only a plist directly inside ~/Library/LaunchAgents is ever acted on (no `..`, no sub-folders, `.plist`);
//   * /System is refused outright, with its own reason, and nothing is offered for it;
//   * /Library items need administrator rights: they are refused here and shown read-only (the safer option;
//     no privileged prompt is wired to this page);
//   * Apple's own labels are refused, and a label that could change the launchctl target is refused;
//   * the plist is moved to the Trash after the job is stopped, never deleted.
// Commands target the user's gui domain only (`gui/<uid>/<label>`), never `system`.

import Foundation

enum LuskoLaunchItemAction: Equatable, Sendable {
    case disable, enable, remove
}

enum LuskoLaunchItemRefusal: Error, Equatable, Sendable {
    /// /System: SIP-protected, nothing is offered.
    case systemProtected
    /// /Library/LaunchAgents and /Library/LaunchDaemons need an administrator.
    case needsAdministrator
    /// Not directly inside ~/Library/LaunchAgents, or the path is not in canonical form.
    case outsideLaunchFolders
    /// A `com.apple.` label.
    case appleJob
    /// Empty, or holds a `/`, whitespace or control character that would change the launchctl target.
    case badLabel
}

struct LuskoLaunchCommand: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    /// False: a failure is expected and ignored (booting out a job that is not loaded).
    let mustSucceed: Bool
}

struct LuskoLaunchItemPlan: Equatable, Sendable {
    let action: LuskoLaunchItemAction
    let label: String
    let plistPath: String
    let commands: [LuskoLaunchCommand]
    /// Moved to the Trash after the commands succeed. Set for `.remove` only.
    let trashPath: String?
}

enum LuskoLaunchItemPlanner {
    static let launchctl = "/bin/launchctl"

    static func userAgentsFolder(home: String) -> String { home + "/Library/LaunchAgents" }

    static func plan(_ action: LuskoLaunchItemAction, item: LuskoLaunchItem, uid: UInt32, home: String)
        -> Result<LuskoLaunchItemPlan, LuskoLaunchItemRefusal> {
        if let refusal = refusal(label: item.label, path: item.plistPath, scope: item.scope, home: home) {
            return .failure(refusal)
        }
        let target = "gui/\(uid)/\(item.label)"
        let commands: [LuskoLaunchCommand]
        switch action {
        case .disable:
            commands = [LuskoLaunchCommand(executable: launchctl, arguments: ["bootout", target], mustSucceed: item.isLoaded),
                        LuskoLaunchCommand(executable: launchctl, arguments: ["disable", target], mustSucceed: true)]
        case .enable:
            commands = [LuskoLaunchCommand(executable: launchctl, arguments: ["enable", target], mustSucceed: true),
                        LuskoLaunchCommand(executable: launchctl, arguments: ["bootstrap", "gui/\(uid)", item.plistPath], mustSucceed: false)]
        case .remove:
            commands = [LuskoLaunchCommand(executable: launchctl, arguments: ["bootout", target], mustSucceed: item.isLoaded)]
        }
        return .success(LuskoLaunchItemPlan(action: action, label: item.label, plistPath: item.plistPath, commands: commands,
                                            trashPath: action == .remove ? item.plistPath : nil))
    }

    /// Why this item cannot be changed here, or nil when it can.
    static func refusal(label: String, path: String, scope: LuskoLaunchItem.Scope, home: String) -> LuskoLaunchItemRefusal? {
        let lower = path.lowercased()
        if lower == "/system" || lower.hasPrefix("/system/") { return .systemProtected }
        if lower.hasPrefix("/library/launchagents/") || lower.hasPrefix("/library/launchdaemons/") { return .needsAdministrator }
        let folder = userAgentsFolder(home: home) + "/"
        let name = String(path.dropFirst(folder.count))
        guard scope == .yourAgents, path.hasPrefix(folder), !name.isEmpty, !name.contains("/"),
              name.hasSuffix(".plist"), !name.hasPrefix("."),
              (path as NSString).standardizingPath == path else { return .outsideLaunchFolders }
        if label.isEmpty || label.unicodeScalars.contains(where: {
            $0 == "/" || CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }) { return .badLabel }
        if label.lowercased().hasPrefix("com.apple.") { return .appleJob }
        return nil
    }

    // MARK: Running a plan

    /// Runs the commands in order. A required command that fails stops the plan BEFORE the Trash step, so a job
    /// that is still running is never orphaned from its file. Returns the error text, or nil on success.
    static func execute(_ plan: LuskoLaunchItemPlan,
                        run: (LuskoLaunchCommand) -> (status: Int32, output: String),
                        trash: (String) -> String?) -> String? {
        for command in plan.commands {
            let result = run(command)
            if result.status != 0 && command.mustSucceed {
                let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                return "launchctl \(command.arguments.first ?? "") failed (\(result.status))" + (detail.isEmpty ? "" : ": " + detail)
            }
        }
        if let path = plan.trashPath { return trash(path) }
        return nil
    }

    // MARK: launchctl print-disabled

    /// Labels `launchctl print-disabled gui/<uid>` marks disabled. Takes `"label" => disabled` and the older
    /// `"label" => true`; anything else is ignored.
    static func disabledLabels(from output: String) -> Set<String> {
        var labels: Set<String> = []
        for line in output.split(separator: "\n") {
            let parts = line.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let state = parts[1].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, state == "disabled" || state == "true" { labels.insert(label) }
        }
        return labels
    }
}
