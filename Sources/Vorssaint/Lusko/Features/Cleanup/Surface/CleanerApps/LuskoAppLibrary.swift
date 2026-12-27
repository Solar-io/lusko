// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Uninstall, the list of installed apps as this Mac has it: which apps may be uninstalled (the Uninstaller's own check),
// when macOS last saw each one opened (Spotlight's record of the bundle), whether it is running, and how big it is. It
// only reads. The names come at once; sizes follow one by one, because a big app takes a while to add up. APP-ONLY.

import AppKit
import CoreServices

@MainActor
final class LuskoAppLibrary: ObservableObject {
    static let shared = LuskoAppLibrary()

    @Published private(set) var apps: [LuskoInstalledApp] = []
    /// The first list has arrived.
    @Published private(set) var isLoaded = false
    /// Sizes are still being added up.
    @Published private(set) var isMeasuring = false

    private var generation = 0
    /// Sizes by path, kept while the bundle's own date stays the same.
    private var known: [String: Size] = [:]

    private struct Size: Sendable {
        let changed: Date?
        let bytes: Int64
    }

    /// Reads the list again. What is shown stays until the new list is there.
    func refresh(_ offered: @escaping @Sendable () -> [InstalledApps.InstalledApp]) {
        generation += 1
        let mine = generation
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path })
        let known = known
        isMeasuring = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var changed: [String: Date] = [:]
            var found: [LuskoInstalledApp] = []
            for app in offered() {
                let path = app.url.path
                changed[path] = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                let isOpen = running.contains(app.url.resolvingSymlinksInPath().path)
                let size = known[path].flatMap { $0.changed == changed[path] ? $0.bytes : nil }
                found.append(LuskoInstalledApp(
                    id: path, name: app.name, bundleID: app.bundleID,
                    opened: isOpen ? .now : Self.lastOpened(app.url).map { .on($0) } ?? .noRecord, bytes: size))
            }
            guard await self?.show(found, mine) == true else { return }
            // A few at a time go to the screen together, so the grid does not move for every one.
            var batch: [String: Size] = [:]
            var last = Date()
            for app in found where app.bytes == nil {
                batch[app.id] = Size(changed: changed[app.id], bytes: AppUninstaller.directorySize(of: app.url, fm: .default))
                if Date().timeIntervalSince(last) > 0.4 {
                    guard await self?.measured(batch, mine) == true else { return }
                    batch = [:]
                    last = Date()
                }
            }
            if await self?.measured(batch, mine) == true { await self?.finish(mine) }
        }
    }

    private func show(_ found: [LuskoInstalledApp], _ mine: Int) -> Bool {
        guard mine == generation else { return false }
        apps = found
        isLoaded = true
        return true
    }

    private func measured(_ sizes: [String: Size], _ mine: Int) -> Bool {
        guard mine == generation else { return false }
        known.merge(sizes) { $1 }
        var next = apps
        for index in next.indices {
            if let size = sizes[next[index].id] { next[index].bytes = size.bytes }
        }
        apps = next
        return true
    }

    private func finish(_ mine: Int) { if mine == generation { isMeasuring = false } }

    /// Spotlight's date for the bundle. Nil where macOS keeps none, or Spotlight does not cover the disk.
    nonisolated static func lastOpened(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

/// App icons, kept, because the grid asks for each one again every time it is drawn.
@MainActor
enum LuskoAppIcons {
    private static let kept: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()

    static func icon(_ path: String) -> NSImage {
        if let icon = kept.object(forKey: path as NSString) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        kept.setObject(icon, forKey: path as NSString)
        return icon
    }
}
