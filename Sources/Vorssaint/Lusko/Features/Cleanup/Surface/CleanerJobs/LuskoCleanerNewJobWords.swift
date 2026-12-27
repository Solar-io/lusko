// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, what the four newer jobs say about themselves, and how their rows group: folders by project with what
// brings each one back, images by where they came from, browser data by browser and profile. Pure. TEST-LINKED.

import Foundation

extension LuskoCleanerJobWords {
    /// Installers, project folders, Docker and browser data. Nil for the jobs Cleaner already had.
    static func newer(_ job: LuskoCleanerJob, _ text: LuskoCleanerText) -> LuskoCleanerJobWords? {
        let s = LuskoCleanerNewJobStrings.localized(text.language)
        switch job {
        case .installers:
            return .init(name: text.s.installers, nav: text.s.installers, symbol: "shippingbox", risk: .look, start: s.installersStart,
                         finds: s.installersFinds, leaves: s.installersLeaves, ticks: s.installersTicks, now: s.installersNow,
                         nothing: s.installersNothing, count: { text.count(s.nInstallers, $0) },
                         say: { text.count(s.nInstallers, $0.count) })
        case .projects:
            return .init(name: text.s.projects, nav: text.s.projects, symbol: "hammer", risk: .look, start: s.projectsStart,
                         finds: s.projectsFinds, leaves: s.projectsLeaves, ticks: s.projectsTicks, now: s.projectsNow,
                         nothing: s.projectsNothing, count: { text.count(s.nFolders, $0) },
                         say: { text.pair(text.count(s.nFolders, $0.count),
                                          text.count(s.nProjects, LuskoCleanerFacts.groups($0).count)) })
        case .docker:
            return .init(name: s.docker, nav: "Docker", symbol: "square.stack.3d.up", risk: .permanent, start: s.dockerStart,
                         finds: s.dockerFinds, leaves: s.dockerLeaves, ticks: s.dockerTicks, now: s.dockerNow,
                         nothing: s.dockerNothing, count: { text.count(s.nImages, $0) },
                         say: { text.count(s.nImages, $0.count) }, erase: s.dockerErase, afterwards: s.dockerSpace)
        case .browsers:
            return .init(name: text.s.browsers, nav: text.s.browsers, symbol: "globe", risk: .permanent, start: s.browsersStart,
                         finds: s.browsersFinds, leaves: s.browsersLeaves, ticks: s.browsersTicks, now: s.browsersNow,
                         nothing: s.browsersNothing, count: { text.count(\.nItems, $0) },
                         say: { text.count(s.nBrowsers, LuskoCleanerBrowserData.browsers($0).count) }, erase: s.browsersErase)
        case .junk, .trash, .large, .duplicates, .photos, .screenshots, .backups, .leftovers:
            return nil
        }
    }
}

extension LuskoCleanerText {
    /// The words of the four newer jobs.
    var newer: LuskoCleanerNewJobStrings { .localized(language) }

    func count(_ forms: String, _ value: Int) -> String {
        fill(LuskoCleanerStrings.form(forms, value, language.countAgreement), number(value))
    }

    /// How much is ticked: with its size, or without one where macOS gives none (cookies, Firefox's history).
    func ticked(_ count: String, _ bytes: Int64) -> String {
        bytes > 0 ? fill(s.ticked, count, size(bytes)) : fill(newer.ticked, count)
    }
}

// MARK: - Project folders

/// One project and its folders that can be built again.
struct LuskoCleanerProject: Identifiable, Equatable {
    /// Its folder.
    let id: String
    var items: [LuskoCleanerItem]

    var name: String { (id as NSString).lastPathComponent }
    var bytes: Int64 { LuskoCleanerFacts.sum(items) }
    var going: Int { items.filter(\.ticked).count }
    var isRecent: Bool { items.contains { $0.marks.contains(.recentlyUsed) } }
    var date: Date? { items.compactMap(\.date).max() }

    /// Biggest first, and the same inside each.
    static func all(_ items: [LuskoCleanerItem]) -> [LuskoCleanerProject] {
        Dictionary(grouping: items) { item in item.path.map { ($0 as NSString).deletingLastPathComponent } ?? item.section }
            .map { LuskoCleanerProject(id: $0, items: $1.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }) }
            .sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    /// Everything but the projects somebody is working on.
    static func quiet(_ items: [LuskoCleanerItem]) -> [LuskoCleanerItem] { items.filter { !$0.marks.contains(.recentlyUsed) } }

    static func folder(_ item: LuskoCleanerItem) -> String { item.path.map { ($0 as NSString).lastPathComponent } ?? item.title }

    /// The command that makes a folder again, by the tool whose file `has` finds in the project. Nil when only the project's
    /// own build knows.
    static func command(for folder: String, has: (String) -> Bool) -> String? {
        let node = has("bun.lock") || has("bun.lockb") ? "bun" : has("pnpm-lock.yaml") ? "pnpm" : has("yarn.lock") ? "yarn" : "npm"
        switch folder {
        case "node_modules": return node + " install"
        case ".next": return node + " run build"
        case ".build": return "swift build"
        case "target": return "cargo build"
        case "Pods": return "pod install"
        case "build", "dist": return nil
        // Anything else the finder offers is a virtual environment, whatever it is called.
        default: return has("uv.lock") ? "uv sync" : has("poetry.lock") ? "poetry install" : "pip install"
        }
    }
}

// MARK: - Docker images

/// What an image is called, and the short number behind it.
struct LuskoCleanerImageName: Equatable {
    var name: String
    var number: String

    /// The finder writes "postgres:15 · 3b9c0a1d2e4f".
    init(_ title: String) {
        let parts = title.components(separatedBy: " · ")
        name = parts.count > 1 ? parts.dropLast().joined(separator: " · ") : title
        number = parts.count > 1 ? parts[parts.count - 1] : ""
    }
}

// MARK: - Browser data

/// One browser, and what each of its profiles holds.
struct LuskoCleanerBrowserData: Identifiable, Equatable {
    struct Profile: Identifiable, Equatable {
        /// Its folder's name; empty for Safari.
        let id: String
        var items: [LuskoCleanerItem]
    }

    /// The bundle identifier.
    let id: String
    var name: String
    var profiles: [Profile]

    var items: [LuskoCleanerItem] { profiles.flatMap(\.items) }
    /// The finder lists what an open browser holds, but nothing of it can be ticked.
    var isOpen: Bool { items.contains { !$0.canTick } }

    /// From ids like "browser:com.google.Chrome/Default/history".
    static func parts(_ id: String) -> (bundle: String, profile: String, data: String)? {
        guard id.hasPrefix("browser:") else { return nil }
        let parts = id.dropFirst("browser:".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return parts.count < 3 ? nil : (parts[0], parts[1..<(parts.count - 1)].joined(separator: "/"), parts[parts.count - 1])
    }

    /// In the order the finder has them.
    static func browsers(_ items: [LuskoCleanerItem]) -> [LuskoCleanerBrowserData] {
        var found: [LuskoCleanerBrowserData] = []
        for item in items {
            guard let parts = parts(item.id) else { continue }
            let suffix = " (" + parts.profile + ")"
            let name = item.section.hasSuffix(suffix) ? String(item.section.dropLast(suffix.count)) : item.section
            let place = found.firstIndex { $0.id == parts.bundle } ?? found.count
            if place == found.count { found.append(.init(id: parts.bundle, name: name, profiles: [])) }
            if let profile = found[place].profiles.firstIndex(where: { $0.id == parts.profile }) {
                found[place].profiles[profile].items.append(item)
            } else {
                found[place].profiles.append(.init(id: parts.profile, items: [item]))
            }
        }
        return found
    }

    /// "History" out of "Chrome (Default) · History".
    static func label(_ item: LuskoCleanerItem) -> String { item.title.components(separatedBy: " · ").last ?? item.title }
}
