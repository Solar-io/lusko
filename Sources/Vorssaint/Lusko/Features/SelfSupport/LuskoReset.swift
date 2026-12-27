// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Reset Lusko": back to a first launch. Settings only records the request and relaunches; the next
// process does the work before it reads anything, so nothing the old one holds is written back over it.
//
// The app's folders go to the Trash, not away. Kept: permissions, the login item, Keychain items, the
// backup folder and its choice, and the records of system changes Lusko still has to undo (sleep,
// microphone, displays, shortcuts, pointer speed, desktop hiding) — losing one would leave the Mac changed.

import Foundation

enum LuskoReset {
    /// When the request was made. Not a `mixer` key, so it never travels in a backup.
    static let pendingKey = "lusko.reset.pending"
    static let failureKey = "lusko.reset.failure"
    /// A request is only honoured by the relaunch it asked for: a quit the user cancelled (uploads still
    /// running) must not reset the app at some later launch.
    static let requestLifetime: TimeInterval = 120

    static let keptKeys: [String] = [
        DefaultsKey.sleepDisabledFlag, DefaultsKey.launchAtLoginWanted,
        DefaultsKey.switcherNativeHotkeysSuppressed, DefaultsKey.systemShortcutsSuppressed,
        DefaultsKey.dockPreviewRestoreAutohide, DefaultsKey.spacesOrderRestore, DefaultsKey.spacesOrderRestartPending,
        DefaultsKey.displaysSwitchedOff, DefaultsKey.displaysSwitchedOffFingerprints,
        DefaultsKey.bluetoothSleepRestorePending, DefaultsKey.fanControlRecoveryNeeded,
        DefaultsKey.fanControlHelperVersion, DefaultsKey.micMuteActive, DefaultsKey.micMuteSavedVolume,
        DefaultsKey.micMuteSavedVolumes, DefaultsKey.micMuteSavedChannelVolumes, DefaultsKey.micMuteMutedDevices,
        // A clean app's first nightly backup must not prune older ones down to the default count.
        LuskoNightlyBackupDefaults.folderKey, LuskoNightlyBackupDefaults.retentionKey,
        LuskoNightlyBackupDefaults.enabledKey,
    ]

    /// Recovery journals inside the support folder, copied into the new one.
    static func keptFiles(mouseJournal: String) -> [String] { [mouseJournal, "share-shield/journal.json"] }

    /// The folders and files under ~/Library that hold this app's data. The support folder is first.
    static func dataPaths(bundleID: String) -> [String] {
        ["Application Support/\(bundleID)", "Caches/\(bundleID)", "WebKit/\(bundleID)",
         "HTTPStorages/\(bundleID)", "HTTPStorages/\(bundleID).binarycookies",
         "Saved Application State/\(bundleID).savedState"]
    }

    /// A mounted cloud drive is served from the support folder, so it has to be disconnected first.
    static func hasMountedDrives(support: URL, mountTable: [String]) -> Bool {
        guard let data = try? Data(contentsOf: support.appendingPathComponent("cloud/state.json")),
              let state = try? JSONDecoder().decode(LuskoCloudStateFile.self, from: data) else { return false }
        return LuskoCloudShutdownPolicy.mountsBlockStop(recorded: state.mounts, mountTable: mountTable)
    }

    static func request(bundleID: String, defaults: LuskoDefaultsStoring, now: Date = Date()) {
        var domain = defaults.persistentDomain(forName: bundleID) ?? [:]
        domain[pendingKey] = now.timeIntervalSince1970
        domain.removeValue(forKey: failureKey)
        defaults.setPersistentDomain(domain, forName: bundleID)
    }

    /// Records the request and calls `relaunch`, which only returns when the app did not quit (the helper
    /// would not start, or the quit was cancelled). The request is withdrawn then, so a later launch the
    /// user starts never wipes anything unasked.
    static func request(bundleID: String, defaults: LuskoDefaultsStoring, relaunch: () -> Void) {
        request(bundleID: bundleID, defaults: defaults)
        relaunch()
        var domain = defaults.persistentDomain(forName: bundleID) ?? [:]
        domain.removeValue(forKey: pendingKey)
        defaults.setPersistentDomain(domain, forName: bundleID)
    }

    /// Carries out a fresh request. When the support folder cannot be moved, nothing is reset and the
    /// reason is left under `failureKey`. Returns true when the app was reset.
    @discardableResult
    static func performIfPending(bundleID: String, library: URL, defaults: LuskoDefaultsStoring,
                                 mouseJournal: String, now: Date = Date(),
                                 fileManager: FileManager = .default,
                                 trash: (URL) throws -> Void,
                                 log: (String) -> Void) -> Bool {
        guard var domain = defaults.persistentDomain(forName: bundleID),
              let requested = domain[pendingKey] as? Double else { return false }
        domain.removeValue(forKey: pendingKey)
        guard abs(now.timeIntervalSince1970 - requested) <= requestLifetime else {
            defaults.setPersistentDomain(domain, forName: bundleID)
            return false
        }

        let support = library.appendingPathComponent("Application Support/\(bundleID)", isDirectory: true)
        var journals: [String: Data] = [:]
        for name in keptFiles(mouseJournal: mouseJournal) {
            journals[name] = try? Data(contentsOf: support.appendingPathComponent(name))
        }
        for (index, relative) in dataPaths(bundleID: bundleID).enumerated() {
            let url = library.appendingPathComponent(relative)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            do {
                try trash(url)
            } catch {
                log("Reset could not move \(url.path) to the Trash: \(error.localizedDescription)")
                guard index == 0 else { continue }
                domain[failureKey] = LuskoFailureReason.describe(error)
                defaults.setPersistentDomain(domain, forName: bundleID)
                return false
            }
        }

        // The folder exists and the preferences are not empty, so an old Mixer install's data is not
        // copied in again by LuskoMigration; the marker does the same for its Keychain items.
        do {
            try fileManager.createDirectory(at: support, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
            for (name, data) in journals {
                let target = support.appendingPathComponent(name)
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
            }
        } catch {
            log("Reset could not rebuild the support folder: \(error.localizedDescription)")
        }
        var clean = domain.filter { keptKeys.contains($0.key) }
        clean[LuskoMigration.keychainDoneKey] = true
        clean[LuskoNightlyBackupDefaults.lastAttemptKey] = now.timeIntervalSince1970
        defaults.setPersistentDomain(clean, forName: bundleID)
        log("Lusko was reset to a clean start.")
        return true
    }
}
