// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Launchers in the menu bar: an icon the user builds themselves. A SINGLE
// launcher runs one item on click; a MENU launcher opens a menu of the items
// the user picked. An item is an app, a script (a file, or shell or AppleScript
// text typed into Settings), a file, a folder or a URL.
//
// Foundation-only decisions: the stored shape, list edits, and what a click
// does. `LuskoLauncherRunner` plans and runs items and
// `Live/LuskoLaunchersLive.swift` draws the icons; neither is needed to test this.
//
// Stored as JSON in `DefaultsKey.luskoMenuBarLaunchers`, a separate key from
// `luskoMenuBarApps` (a plain [String] other code reads and writes), so the
// older entries load exactly as before.

import Foundation

struct LuskoLauncherIcon: Codable, Equatable {
    enum Style: String, Codable { case symbol, appIcon, image }
    var style: Style
    /// symbol: an SF Symbol name. image: an absolute file path. appIcon: unused
    /// (the item's own icon is drawn).
    var value: String

    static let `default` = LuskoLauncherIcon(style: .symbol, value: "bolt.fill")
}

struct LuskoLauncherItem: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case app, scriptFile, shell, appleScript, file, folder, url
    }

    var id: UUID
    var kind: Kind
    var name: String
    /// app: bundle id or absolute path. scriptFile/file/folder: a path (`~` allowed).
    /// shell/appleScript: the script text. url: the address.
    var target: String
    var icon: LuskoLauncherIcon

    init(id: UUID = UUID(), kind: Kind, name: String, target: String,
         icon: LuskoLauncherIcon? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.target = target
        self.icon = icon ?? LuskoLauncherModel.defaultIcon(for: kind)
    }

    var isScript: Bool { kind == .scriptFile || kind == .shell || kind == .appleScript }
}

struct LuskoLauncher: Codable, Equatable, Identifiable {
    enum Style: String, Codable { case single, menu }

    var id: UUID
    var name: String
    var style: Style
    var icon: LuskoLauncherIcon
    var items: [LuskoLauncherItem]

    init(id: UUID = UUID(), name: String, style: Style, icon: LuskoLauncherIcon = .default,
         items: [LuskoLauncherItem] = []) {
        self.id = id
        self.name = name
        self.style = style
        self.icon = icon
        self.items = items
    }
}

enum LuskoLauncherModel {
    static let featureID = "menubar.launcher"

    static func defaultIcon(for kind: LuskoLauncherItem.Kind) -> LuskoLauncherIcon {
        switch kind {
        case .app: return .init(style: .appIcon, value: "")
        case .scriptFile, .shell: return .init(style: .symbol, value: "terminal")
        case .appleScript: return .init(style: .symbol, value: "applescript")
        case .file: return .init(style: .symbol, value: "doc")
        case .folder: return .init(style: .symbol, value: "folder")
        case .url: return .init(style: .symbol, value: "link")
        }
    }

    // MARK: Storage

    /// Unreadable or empty storage is "no launchers", never a crash.
    static func decode(_ json: String?) -> [LuskoLauncher] {
        guard let json, let data = json.data(using: .utf8),
              let list = try? JSONDecoder().decode([LuskoLauncher].self, from: data) else { return [] }
        return normalized(list)
    }

    static func encode(_ list: [LuskoLauncher]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(normalized(list)),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// Duplicate launcher ids (a hand-edited backup) keep the first; a single
    /// launcher holds at most one item.
    static func normalized(_ list: [LuskoLauncher]) -> [LuskoLauncher] {
        var seen = Set<UUID>()
        return list.compactMap { launcher in
            guard seen.insert(launcher.id).inserted else { return nil }
            var copy = launcher
            if copy.style == .single { copy.items = Array(copy.items.prefix(1)) }
            return copy
        }
    }

    // MARK: Edits

    static func adding(_ launcher: LuskoLauncher, to list: [LuskoLauncher]) -> [LuskoLauncher] {
        list.contains { $0.id == launcher.id } ? list : list + [launcher]
    }

    static func replacing(_ launcher: LuskoLauncher, in list: [LuskoLauncher]) -> [LuskoLauncher] {
        list.map { $0.id == launcher.id ? launcher : $0 }
    }

    static func removing(_ id: UUID, from list: [LuskoLauncher]) -> [LuskoLauncher] {
        list.filter { $0.id != id }
    }

    static func moving<T>(at index: Int, by delta: Int, in list: [T]) -> [T] {
        guard list.indices.contains(index) else { return list }
        let target = min(max(index + delta, 0), list.count - 1)
        guard target != index else { return list }
        var copy = list
        copy.insert(copy.remove(at: index), at: target)
        return copy
    }

    /// A drop: the element `id` takes the slot of `target` and the rest close
    /// up around it. It is the arrows' move by the distance between the two, so
    /// a drag lands where the same number of arrow clicks would. An id that is
    /// not in the list leaves it as it was.
    static func moving<T: Identifiable>(_ id: T.ID, onto target: T.ID, in list: [T]) -> [T] {
        guard let from = list.firstIndex(where: { $0.id == id }),
              let to = list.firstIndex(where: { $0.id == target }) else { return list }
        return moving(at: from, by: to - from, in: list)
    }

    /// Drops one item onto another inside the same launcher. Items keep their
    /// ids, kinds and targets, so nothing a click has approved changes.
    static func movingItem(_ itemID: UUID, onto targetID: UUID, in launcher: LuskoLauncher) -> LuskoLauncher {
        var copy = launcher
        copy.items = moving(itemID, onto: targetID, in: launcher.items)
        return copy
    }

    /// Adds `item` to a launcher. A single launcher holds one item, so a new
    /// one replaces it.
    static func adding(_ item: LuskoLauncherItem, to launcher: LuskoLauncher) -> LuskoLauncher {
        var copy = launcher
        copy.items = launcher.style == .single ? [item] : launcher.items + [item]
        return copy
    }

    /// Switching to single keeps the first item only.
    static func setting(style: LuskoLauncher.Style, on launcher: LuskoLauncher) -> LuskoLauncher {
        var copy = launcher
        copy.style = style
        if style == .single { copy.items = Array(copy.items.prefix(1)) }
        return copy
    }

    // MARK: Clicks

    enum Click: Equatable {
        case run(LuskoLauncherItem)
        case showMenu
        case showEmptyHint
    }

    /// A single launcher runs its item; a menu launcher always opens its menu
    /// (even with one item, so a menu never fires by surprise).
    static func route(_ launcher: LuskoLauncher) -> Click {
        switch launcher.style {
        case .single:
            return launcher.items.first.map(Click.run) ?? .showEmptyHint
        case .menu:
            return launcher.items.isEmpty ? .showEmptyHint : .showMenu
        }
    }

    // MARK: Slots

    static func slots(for list: [LuskoLauncher]) -> [LuskoStatusItemSlot] {
        list.map {
            LuskoStatusItemSlot(featureID: featureID, instanceID: $0.id.uuidString,
                                title: $0.name, symbolName: $0.icon.value)
        }
    }

    static func displayName(of item: LuskoLauncherItem) -> String {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        switch item.kind {
        case .app, .scriptFile, .file, .folder:
            let last = ((item.target as NSString).expandingTildeInPath as NSString).lastPathComponent
            return last.isEmpty ? item.target : last
        case .url: return item.target
        case .shell, .appleScript:
            return item.target.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Script"
        }
    }
}
