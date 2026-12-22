// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What a desk setup remembers, and the small private file it lives in (`desk-setups.json`, owner-only, in the
// settings backup). The file holds window titles (docs/PRIVACY.md). All coordinates are Accessibility's:
// origin at the top left of the main monitor, y growing downwards. TEST-LINKED.

import Foundation

struct LuskoDeskRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }

    func overlap(_ other: LuskoDeskRect) -> Double {
        max(0, min(maxX, other.maxX) - max(x, other.x)) * max(0, min(maxY, other.maxY) - max(y, other.y))
    }
}

struct LuskoDeskMonitor: Codable, Equatable {
    /// The display's UUID, stable across restarts.
    var id: String
    var name: String
    var frame: LuskoDeskRect
    /// The frame without the menu bar and the Dock. Window positions are relative to it.
    var usable: LuskoDeskRect
}

struct LuskoDeskWindow: Codable, Equatable {
    /// Bundle identifier.
    var app: String
    var appName: String
    var title: String
    /// Kept per window, so each entry says by itself where it belongs.
    var monitor: LuskoDeskMonitor
    /// Position from the usable area's top left corner, and size.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// The window's identity while its app keeps running.
    var processID: Int32
    var launchTime: Double
    var windowID: UInt32

    var key: WindowLayoutWindowKey {
        WindowLayoutWindowKey(processID: processID, processLaunchTime: launchTime, windowID: windowID)
    }
}

struct LuskoDeskSetup: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// `GlobalShortcut.storageValue`, or nil for none.
    var shortcut: String?
    /// Every monitor connected when it was saved, with or without windows.
    var monitors: [LuskoDeskMonitor]
    /// In window id order (creation order), which is also the order the last matching rule follows.
    var windows: [LuskoDeskWindow]

    var globalShortcut: GlobalShortcut? { shortcut.flatMap { GlobalShortcut(storageValue: $0) } }
}

struct LuskoDeskSetupsStore {
    static let fileName = "desk-setups.json"
    static let version = 1

    private struct File: Codable {
        var version: Int
        var setups: [LuskoDeskSetup]
    }

    /// nil outside a real app bundle: nothing is read or written.
    let container: URL?

    init(container: URL? = PrivateFileStore.containerURL) {
        self.container = container
    }

    var url: URL? { container?.appendingPathComponent(Self.fileName) }

    func load() -> [LuskoDeskSetup] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return decode(data) ?? []
    }

    private func decode(_ data: Data) -> [LuskoDeskSetup]? {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.version == Self.version else { return nil }
        // The file can come from an imported backup: a repeated id would give two rows one identity.
        var ids = Set<String>()
        return file.setups.filter { ids.insert($0.id).inserted }
    }

    private static func encode(_ setups: [LuskoDeskSetup]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(File(version: version, setups: setups))
    }

    // MARK: Settings backup

    /// The file as a settings backup carries it: window titles can name people, documents and pages, so they are
    /// blanked. Only what this build knows is written out again. nil (left out of the backup) when unreadable.
    static func portable(_ data: Data) -> Data? {
        guard var setups = LuskoDeskSetupsStore(container: nil).decode(data) else { return nil }
        for setup in setups.indices {
            for window in setups[setup].windows.indices { setups[setup].windows[window].title = "" }
        }
        return encode(setups)
    }

    /// A restore keeps this Mac's own titles where the setup and the window are the same ones.
    static func restored(_ restored: Data, _ local: Data?) -> Data {
        let store = LuskoDeskSetupsStore(container: nil)
        guard let local, var setups = store.decode(restored), let here = store.decode(local) else { return restored }
        for setup in setups.indices {
            guard let mine = here.first(where: { $0.id == setups[setup].id }) else { continue }
            for index in setups[setup].windows.indices {
                let window = setups[setup].windows[index]
                guard window.title.isEmpty,
                      let same = mine.windows.first(where: { $0.key == window.key && $0.app == window.app })
                else { continue }
                setups[setup].windows[index].title = same.title
            }
        }
        return encode(setups) ?? restored
    }

    /// Which hot key slot gets which shortcut: nine at most, whatever the file holds.
    static func registrations(_ setups: [LuskoDeskSetup]) -> [(slot: Int, id: String, shortcut: GlobalShortcut)] {
        setups.prefix(LuskoDeskSetupsDefaults.maximumSetups).enumerated().compactMap { slot, setup in
            setup.globalShortcut.map { (slot, setup.id, $0) }
        }
    }

    /// A file this build cannot read is moved aside first, never written over.
    @discardableResult
    func save(_ setups: [LuskoDeskSetup]) -> Bool {
        guard let container, let url,
              PrivateFileStore.createDirectory(at: container, container: container) else { return false }
        if let old = try? Data(contentsOf: url), decode(old) == nil {
            let aside = container.appendingPathComponent("desk-setups.unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            guard (try? FileManager.default.moveItem(at: url, to: aside)) != nil else { return false }
        }
        guard let data = Self.encode(setups) else { return false }
        return PrivateFileStore.write(data, to: url)
    }

    /// The setup that holds `shortcut`, leaving `excluding` out.
    static func holder(of shortcut: GlobalShortcut, in setups: [LuskoDeskSetup],
                       excluding: String? = nil) -> LuskoDeskSetup? {
        setups.first { $0.id != excluding && $0.globalShortcut == shortcut }
    }

    /// "Setup N" with the lowest N no setup is called yet.
    static func nextName(_ setups: [LuskoDeskSetup], name: (Int) -> String) -> String {
        var number = 1
        while setups.contains(where: { $0.name == name(number) }) { number += 1 }
        return name(number)
    }
}
