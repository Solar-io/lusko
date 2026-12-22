// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, phase 1 (2026-11-05): the list of launch items that are installed on this
// Mac (items in the user's own LaunchAgents folder can be turned off or removed; see LuskoLaunchItemPlan), running or not, each with its plist path and the app that owns it. It is the most direct answer to
// "programs I don't use any more". PURE and TEST-LINKED: the file reading lives in `Live/`.
//
// Only the LaunchAgents and LaunchDaemons folders in ~/Library and /Library are covered. The records behind
// System Settings > Login Items & Extensions (Background Task Management) cannot be read without
// administrator rights, so they are not listed and the window says so.

import Foundation

struct LuskoLaunchItem: Equatable, Sendable, Identifiable {
    enum Scope: String, Sendable {
        case yourAgents, allUsersAgents, allUsersDaemons
    }

    let label: String
    let plistPath: String
    let scope: Scope
    /// What it runs: `Program`, else the first `ProgramArguments` entry.
    let program: String?
    /// The program or its script is an absolute path that no longer exists: the app was removed, the item was not.
    let programMissing: Bool
    let ownerApp: String?
    let runAtLoad: Bool
    let keepAlive: Bool
    let disabledInPlist: Bool
    let isLoaded: Bool
    let runningPID: Int32?
    /// `launchctl print-disabled` lists it as disabled (set by the scanner; false when unknown).
    var launchdDisabled = false

    var id: String { plistPath }
    var isRunning: Bool { runningPID != nil }
}

enum LuskoLaunchItems {
    static let interpreters: Set<String> = ["env", "python", "python3", "node", "ruby", "perl", "bash", "zsh", "sh",
                                            "osascript", "java", "bun", "deno", "php"]

    /// The thing the job really runs: `Program`, or the first argument, or the script behind an interpreter.
    static func target(of plist: [String: Any]) -> String? {
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        let first = (plist["Program"] as? String) ?? arguments.first
        guard let first else { return nil }
        let name = (first as NSString).lastPathComponent
        if interpreters.contains(name) || name.hasPrefix("python") {
            if let script = arguments.dropFirst().first(where: { $0.hasPrefix("/") }) { return script }
        }
        return first
    }

    /// The item for one plist, or nil when it has no label.
    /// - Parameters:
    ///   - appForBundleID: resolves `AssociatedBundleIdentifiers` to an app name (the app asks Launch Services).
    ///   - fileExists: injected so the "program is missing" rule is testable.
    static func item(plist: [String: Any], path: String, scope: LuskoLaunchItem.Scope,
                     loadedPIDs: [String: Int32?],
                     appForBundleID: (String) -> String?,
                     fileExists: (String) -> Bool) -> LuskoLaunchItem? {
        guard let label = (plist["Label"] as? String) ?? labelFromFileName(path), !label.isEmpty else { return nil }
        let target = target(of: plist)
        let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        let missing = target.map { $0.hasPrefix("/") && !fileExists($0) } ?? false

        var owner = [target, program, path].compactMap { $0 }
            .compactMap(LuskoProcessOriginClassifier.bundleContaining)
            .compactMap { LuskoProcessOriginClassifier.appName(bundlePath: $0) }.first
        if owner == nil {
            let ids = plist["AssociatedBundleIdentifiers"] as? [String]
                ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
            owner = ids.compactMap(appForBundleID).first
        }

        let keepAlive: Bool
        switch plist["KeepAlive"] {
        case let flag as Bool: keepAlive = flag
        case is [String: Any]: keepAlive = true
        default: keepAlive = false
        }
        let loaded = loadedPIDs[label]
        return LuskoLaunchItem(label: label, plistPath: path, scope: scope, program: program, programMissing: missing,
                               ownerApp: owner, runAtLoad: (plist["RunAtLoad"] as? Bool) ?? false,
                               keepAlive: keepAlive, disabledInPlist: (plist["Disabled"] as? Bool) ?? false,
                               isLoaded: loaded != nil, runningPID: loaded ?? nil)
    }

    private static func labelFromFileName(_ path: String) -> String? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return name.isEmpty ? nil : name
    }

    /// Items that are not running first, the leftovers (program gone) at the very top, then by label.
    static func ordered(_ items: [LuskoLaunchItem]) -> [LuskoLaunchItem] {
        items.sorted { lhs, rhs in
            if lhs.programMissing != rhs.programMissing { return lhs.programMissing }
            if lhs.isRunning != rhs.isRunning { return !lhs.isRunning }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }
}
