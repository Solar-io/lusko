// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Startup, what starts on its own, as rows a person can read: a name instead of a label, when it starts in words, and
// whether this screen may switch it. The list and the guards are the Processes tab's (`LuskoLaunchItems`,
// `LuskoLaunchItemPlanner`); this only decides how they are shown. PURE and TEST-LINKED.

import Foundation

struct LuskoStartupRow: Identifiable, Equatable, Sendable {
    enum When: Equatable, Sendable { case always, login, needed }

    let item: LuskoLaunchItem
    let title: String
    let when: When
    let isOn: Bool
    /// In your own LaunchAgents folder and not Apple's, so a switch may turn it off and on.
    let canSwitch: Bool

    var id: String { item.id }
}

enum LuskoStartup {
    /// In the order the screen shows them.
    enum Section: Int, CaseIterable, Sendable {
        /// The program is gone; its startup entry is not.
        case gone
        case login
        case needed
        /// For everyone on this Mac, or Apple's: only to look at.
        case locked
    }

    static func row(_ item: LuskoLaunchItem, uid: UInt32, home: String) -> LuskoStartupRow {
        var canSwitch = false
        if case .success = LuskoLaunchItemPlanner.plan(.disable, item: item, uid: uid, home: home) { canSwitch = true }
        return LuskoStartupRow(
            item: item, title: title(item), when: item.keepAlive ? .always : item.runAtLoad ? .login : .needed,
            // `Disabled` in the file only counts while launchd has not loaded it anyway.
            isOn: !item.launchdDisabled && !(item.disabledInPlist && !item.isLoaded), canSwitch: canSwitch)
    }

    static func section(_ row: LuskoStartupRow) -> Section {
        if !row.canSwitch { return .locked }
        if row.item.programMissing { return .gone }
        return row.when == .needed ? .needed : .login
    }

    struct Part: Identifiable, Equatable {
        let section: Section
        let rows: [LuskoStartupRow]
        var id: Int { section.rawValue }
    }

    /// Every section that has rows, each in the order of its names.
    static func sections(_ rows: [LuskoStartupRow]) -> [Part] {
        Section.allCases.compactMap { section in
            let own = rows.filter { self.section($0) == section }.sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
            return own.isEmpty ? nil : Part(section: section, rows: own)
        }
    }

    /// What is on and starts by itself when you log in or the Mac starts.
    static func starting(_ rows: [LuskoStartupRow]) -> Int { rows.filter { $0.isOn && $0.when != .needed }.count }

    // MARK: Names

    private static let plain: Set<String> = ["agent", "helper", "daemon", "launcher", "updater", "update", "service", "server",
                                             "login", "startup", "main", "app", "xpc", "wake", "system"]

    /// The app it belongs to, else what is left of its label without the "com.company." in front.
    static func title(_ item: LuskoLaunchItem) -> String {
        if let owner = item.ownerApp, !owner.isEmpty { return owner }
        return title(label: item.label)
    }

    static func title(label: String) -> String {
        let parts = label.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return label }
        let rest = Array(parts.dropFirst(2))
        // "com.docker.helper" says more as "docker helper" than as "helper".
        let says = rest.contains { !plain.contains($0.lowercased()) }
        return (says ? rest : Array(parts.dropFirst())).joined(separator: " ")
    }
}

// MARK: - Apps that open at login

/// An app that starts at login by itself: from "Open at Login" in System Settings, as System Events tells it, or because a
/// helper inside its bundle is loaded in launchd. Only System Settings can switch these.
struct LuskoLoginApp: Identifiable, Equatable, Sendable {
    let name: String
    let path: String
    /// The helper that is loaded, for an app that starts one of its own.
    var helper: String?
    var id: String { path }

    /// What an installed app carries in Contents/Library to be started without being opened.
    struct Carrier: Equatable, Sendable {
        let name: String
        let path: String
        /// Bundle ids of its LoginItems and the names of its LaunchAgents and LaunchDaemons files.
        let labels: [String]
    }

    /// The apps with a helper launchd has loaded, one row each. `listed` are the labels that have a row of their own.
    static func helping(_ carriers: [Carrier], loaded: Set<String>, listed: Set<String>) -> [LuskoLoginApp] {
        carriers.compactMap { carrier in
            guard let label = carrier.labels.sorted().first(where: { loaded.contains($0) && !listed.contains($0) }) else { return nil }
            return LuskoLoginApp(name: carrier.name, path: carrier.path, helper: label)
        }
    }

    /// Both lists as one, by name. An app in both is there once.
    static func joined(_ told: [LuskoLoginApp], _ helping: [LuskoLoginApp]) -> [LuskoLoginApp] {
        let paths = Set(told.map(\.path))
        return (told + helping.filter { !paths.contains($0.path) }).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// One line per item, name and path with a tab between. Anything else is left out.
    static let script = """
    set lines_ to ""
    tell application "System Events"
        repeat with entry_ in login items
            set lines_ to lines_ & (name of entry_) & tab & (path of entry_) & linefeed
        end repeat
    end tell
    return lines_
    """

    static func parse(_ output: String) -> [LuskoLoginApp] {
        var seen: Set<String> = []
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return nil }
            var path = parts[1]
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), seen.insert(path).inserted else { return nil }
            let name = parts[0].isEmpty ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : parts[0]
            return LuskoLoginApp(name: name, path: path)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
