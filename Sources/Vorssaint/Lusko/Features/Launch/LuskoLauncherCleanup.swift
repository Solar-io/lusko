// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Upgrade cleanup for the REMOVED launcher-app feature (WP-L4). Earlier builds could write one stub
// `.app` per module into `~/Applications/Mixer Apps` (`Mixer Dev Apps`). Mixer no longer makes them,
// so on first launch this moves the ones it made to the Trash, once, and forgets the old defaults.
//
// DATA INTEGRITY. A bundle is removed only when its Info.plist carries the `MixerLauncher` marker
// (well-formed, schema 1) whose `owner` is one of Mixer's own bundle ids. Anything else in the folder,
// a stray "Foo.app" included, is never touched. Removal is the Trash, never a delete.

import Foundation

struct LuskoLauncherMarker: Equatable, Sendable {
    static let plistKey = "MixerLauncher"
    static let schema = 1

    let address: String
    let owner: String
    let fingerprint: String

    /// Reads the marker out of an Info.plist dictionary. Nil for anything that is not a well-formed
    /// schema-1 marker, which makes that bundle foreign.
    init?(plist: [String: Any]) {
        guard let raw = plist[Self.plistKey] as? [String: Any],
              raw["schema"] as? Int == Self.schema,
              let address = raw["address"] as? String,
              let owner = raw["owner"] as? String,
              let fingerprint = raw["fingerprint"] as? String else { return nil }
        self.address = address
        self.owner = owner
        self.fingerprint = fingerprint
    }
}

enum LuskoLauncherCleanup {
    static let doneKey = "mixer.launcherCleanup.done"
    static let directoryKey = "mixer.launchers.directory"
    /// The retired `mixer.launchers.*` preference keys.
    static let retiredKeys = ["enabled", "directory", "kinds", "included", "excluded"].map { "mixer.launchers.\($0)" }

    /// Lusko's own bundle ids: a marker naming either one is ours (the folders are per variant, but a
    /// release build finding a dev launcher is still looking at a Lusko launcher).
    static var owners: Set<String> { Set(LuskoCloudVariant.allCases.map(\.bundleID)).union(LuskoMigration.legacyBundleIDs) }

    static func defaultDirectories(home: String) -> [URL] {
        let apps = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Applications", isDirectory: true)
        return ["Mixer Apps", "Mixer Dev Apps"].map { apps.appendingPathComponent($0, isDirectory: true) }
    }

    /// File names in `directory` that are `.app` bundles carrying Lusko's launcher marker.
    static func ownedBundles(in directory: URL, owners: Set<String>) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }.filter { name in
            let plist = directory.appendingPathComponent(name).appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: plist),
                  let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let marker = LuskoLauncherMarker(plist: dict) else { return false }
            return owners.contains(marker.owner)
        }.sorted()
    }

    /// Trashes the owned bundles in each directory. `trash` is the Trash move (injectable for tests).
    @discardableResult
    static func removeOwned(in directories: [URL], owners: Set<String>,
                            trash: (URL) throws -> Void) -> (removed: [String], failures: [String]) {
        var removed: [String] = []
        var failures: [String] = []
        for directory in directories {
            for name in ownedBundles(in: directory, owners: owners) {
                do { try trash(directory.appendingPathComponent(name)); removed.append(name) }
                catch { failures.append("\(name): \(error.localizedDescription)") }
            }
        }
        return (removed, failures)
    }

    /// Runs once per install. The folder from the old "choose folder" setting is cleaned too (same marker
    /// rule). The flag is set and the old defaults dropped only when nothing failed, so a failure retries.
    /// Nil when it already ran.
    @discardableResult
    static func runOnce(defaults: UserDefaults, home: String, owners: Set<String>,
                        trash: (URL) throws -> Void) -> (removed: [String], failures: [String])? {
        guard !defaults.bool(forKey: doneKey) else { return nil }
        var directories = defaultDirectories(home: home)
        if let custom = defaults.string(forKey: directoryKey)?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            directories.append(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true))
        }
        let result = removeOwned(in: directories, owners: owners, trash: trash)
        if result.failures.isEmpty {
            for key in retiredKeys { defaults.removeObject(forKey: key) }
            defaults.set(true, forKey: doneKey)
        }
        return result
    }

    /// App entry point: the real Trash.
    static func runAtLaunch() {
        runOnce(defaults: .standard, home: NSHomeDirectory(), owners: owners) {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    }
}
