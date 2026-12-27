// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The nightly local backup: the LIVE half (timer, background write, folder
// picker, status). The rules are in Lusko/Features/Backup/LuskoNightlyBackupSupport.swift,
// which is unit-tested; this file is not compiled into the test binary (Bridge is
// AppKit and SwiftUI) and only wires those rules to the app.
//
// What it does: checks every half hour, and at most once a day, from 02:00 local
// time, writes the same file as Settings > Advanced > Export to the chosen folder
// (default: Application Support/Lusko Backups, outside the app's own support folder
// so uninstalling Lusko never deletes the user's backups, and no privacy prompt
// fires at night), then keeps the newest `retention` backups. The write runs on a
// background task; the only main-thread work is the scratchpad flush.

import AppKit
import SwiftUI

@MainActor
final class LuskoNightlyBackup: ObservableObject {
    static let shared = LuskoNightlyBackup()

    @Published private(set) var folder: URL
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var running = false

    private static let checkInterval: TimeInterval = 30 * 60
    private static let firstCheckDelay: TimeInterval = 90
    private var timer: Timer?

    private init() {
        let defaults = UserDefaults.standard
        folder = Self.storedFolder(defaults)
        lastSuccess = (defaults.object(forKey: LuskoNightlyBackupDefaults.lastSuccessKey) as? Double)
            .map(Date.init(timeIntervalSince1970:))
        lastError = defaults.string(forKey: LuskoNightlyBackupDefaults.lastErrorKey)
    }

    /// Starts the schedule. Launch is not delayed: the first check comes a minute and a half later.
    func start() {
        guard timer == nil else { return }
        // A drive with backups on it came back: take out what was deleted while it was away.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: nil) { _ in
            LuskoBackupScrub.retry()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.firstCheckDelay) { [weak self] in
            Task { @MainActor in self?.checkIfDue() }
        }
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The Settings button: a backup now, whether or not today's has run.
    func backUpNow() {
        startRun()
    }

    /// Folder choice. Earlier backups stay where they are; retention applies to the new folder.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        LuskoBackupScrub.remember(folder)  // earlier backups stay there, and deleted clips still have to leave them
        LuskoBackupScrub.remember(url)
        UserDefaults.standard.set(url.path, forKey: LuskoNightlyBackupDefaults.folderKey)
        folder = url
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    // MARK: Schedule

    private func checkIfDue() {
        LuskoBackupScrub.retry()
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: LuskoNightlyBackupDefaults.enabledKey) as? Bool ?? true else { return }
        let lastAttempt = (defaults.object(forKey: LuskoNightlyBackupDefaults.lastAttemptKey) as? Double)
            .map(Date.init(timeIntervalSince1970:))
        guard LuskoNightlyBackupSupport.isDue(now: Date(), lastAttempt: lastAttempt) else { return }
        startRun()
    }

    private func startRun() {
        guard !running else { return }
        running = true
        let when = Date()
        let defaults = UserDefaults.standard
        defaults.set(when.timeIntervalSince1970, forKey: LuskoNightlyBackupDefaults.lastAttemptKey)
        // The only main-thread step: the scratchpad's pending edit reaches disk before its file is read.
        ScratchpadService.shared.prepareForSettingsBackup()
        let destination = folder
        let keep = LuskoNightlyBackupSupport.retention(
            defaults.object(forKey: LuskoNightlyBackupDefaults.retentionKey) == nil
                ? nil : defaults.integer(forKey: LuskoNightlyBackupDefaults.retentionKey))
        Task.detached(priority: .utility) {
            let failure = Self.writeBackup(to: destination, keep: keep, at: when)
            await MainActor.run { LuskoNightlyBackup.shared.finish(failure: failure, at: when) }
        }
    }

    /// Nonisolated: builds the file and writes it. Returns why it failed, or nil.
    private nonisolated static func writeBackup(to folder: URL, keep: Int, at when: Date) -> String? {
        // A clip deleted while the file is being built leaves it as soon as it is written.
        LuskoBackupScrub.writing(to: folder) { buildAndWrite(to: folder, keep: keep, at: when) }
    }

    private nonisolated static func buildAndWrite(to folder: URL, keep: Int, at when: Date) -> String? {
        guard let data = SettingsBackupSupport.exportData() else {
            LuskoAppLog.shared.add("backup", "Backup failed: \(LuskoStrings.nightlyCouldNotBuild)")
            return LuskoStrings.nightlyCouldNotBuild
        }
        do {
            try LuskoNightlyBackupSupport.write(
                data, named: LuskoNightlyBackupSupport.fileName(for: when), in: folder, keep: keep)
            LuskoAppLog.shared.add("backup", "Backup written to \(folder.path).")
            return nil
        } catch {
            LuskoAppLog.shared.add("backup", "Backup to \(folder.path) failed: \(error.localizedDescription)")
            return LuskoFailureReason.describe(error)
        }
    }

    private func finish(failure: String?, at when: Date) {
        running = false
        let defaults = UserDefaults.standard
        if let failure {
            lastError = LuskoStrings.nightlyFailed(failure)
            defaults.set(lastError, forKey: LuskoNightlyBackupDefaults.lastErrorKey)
        } else {
            lastSuccess = when
            lastError = nil
            defaults.set(when.timeIntervalSince1970, forKey: LuskoNightlyBackupDefaults.lastSuccessKey)
            defaults.removeObject(forKey: LuskoNightlyBackupDefaults.lastErrorKey)
        }
    }

    private static func storedFolder(_ defaults: UserDefaults) -> URL {
        if let stored = defaults.string(forKey: LuskoNightlyBackupDefaults.folderKey), !stored.isEmpty {
            return URL(fileURLWithPath: stored, isDirectory: true)
        }
        return LuskoConfigPaths.containerURL.deletingLastPathComponent()
            .appendingPathComponent("Lusko Backups", isDirectory: true)
    }
}

/// The Advanced page section for the nightly backup.
struct LuskoNightlyBackupSection: View {
    @ObservedObject private var backup = LuskoNightlyBackup.shared
    @AppStorage(LuskoNightlyBackupDefaults.enabledKey) private var enabled = true
    @AppStorage(LuskoNightlyBackupDefaults.retentionKey) private var retention = LuskoNightlyBackupDefaults.defaultRetention

    var body: some View {
        Section(LuskoStrings.nightlyTitle) {
            Text(LuskoStrings.nightlyDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(LuskoStrings.nightlyEnabledToggle, isOn: $enabled)
            LabeledContent(LuskoStrings.nightlyFolderLabel) {
                Text(backup.folder.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            HStack(spacing: 10) {
                Button(LuskoStrings.nightlyChooseFolder) { backup.chooseFolder() }
                Button(LuskoStrings.nightlyShowInFinder) { backup.revealFolder() }
            }
            Stepper(value: $retention, in: LuskoNightlyBackupDefaults.retentionRange) {
                LabeledContent(LuskoStrings.nightlyRetentionLabel) {
                    Text(LuskoStrings.nightlyRetentionValue(retention))
                }
            }
            LabeledContent(LuskoStrings.nightlyLastBackupLabel) {
                if let last = backup.lastSuccess {
                    Text(last.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text(LuskoStrings.nightlyNever)
                }
            }
            if let error = backup.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            Button {
                backup.backUpNow()
            } label: {
                Label(backup.running ? LuskoStrings.nightlyWorking : LuskoStrings.nightlyBackUpNow,
                      systemImage: "clock.arrow.circlepath")
            }
            .disabled(backup.running)
        }
    }
}
