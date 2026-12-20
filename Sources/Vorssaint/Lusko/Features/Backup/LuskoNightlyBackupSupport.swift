// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The nightly local backup, decisions only: when one is due, what it is called,
// which older ones retention removes, and the write itself. Foundation only and
// unit-tested with an injected clock and a temporary folder. The timer, the
// background queue and the Settings section live in Lusko/Bridge, which the
// test binary does not compile.
//
// Pruning only ever touches files named the way this file names them. A folder
// the user points at can hold anything else, and none of it is ours to remove.

import Foundation

enum LuskoNightlyBackupDefaults {
    static let enabledKey = "mixer.backup.enabled"
    static let retentionKey = "mixer.backup.retention"
    /// The folder the user chose. A path means nothing on another Mac, so it never travels.
    static let folderKey = "mixer.backup.folder"
    /// Seconds since 1970. The attempt drives the schedule; the success drives what Settings shows.
    static let lastAttemptKey = "mixer.backup.lastAttempt"
    static let lastSuccessKey = "mixer.backup.lastSuccess"
    static let lastErrorKey = "mixer.backup.lastError"

    static let defaultRetention = 14
    static let retentionRange = 1...90

    /// On by default, keeping 14, and both travel with a settings export.
    static let registered: [String: Any] = [enabledKey: true, retentionKey: defaultRetention]

    /// Written by the backup on this Mac and never exported or imported. The folder is
    /// also caught by the "folder" rule in LuskoSettingsBundle; it is listed for clarity.
    static let machineState = [folderKey, lastAttemptKey, lastSuccessKey, lastErrorKey]
}

enum LuskoNightlyBackupSupport {
    /// The earliest local hour a nightly backup starts. Before it, the day's backup waits.
    static let earliestHour = 2

    static let filePrefix = "Lusko Backup "
    static let fileExtension = "plist"

    // MARK: Names

    /// `Lusko Backup 2026-11-25 023000.plist`, in local time. The stamp is fixed width, so
    /// sorting names sorts backups by time.
    static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        return filePrefix + formatter.string(from: date) + "." + fileExtension
    }

    /// Whether `name` is one a nightly backup wrote.
    static func isBackupName(_ name: String) -> Bool {
        guard name.hasPrefix(filePrefix), name.hasSuffix("." + fileExtension) else { return false }
        let stamp = Array(name.dropFirst(filePrefix.count).dropLast(fileExtension.count + 1))
        guard stamp.count == 17 else { return false }
        let digits = Set("0123456789")
        for (index, character) in stamp.enumerated() {
            switch index {
            case 4, 7: guard character == "-" else { return false }
            case 10: guard character == " " else { return false }
            default: guard digits.contains(character) else { return false }
            }
        }
        return true
    }

    // MARK: Retention

    /// Clamps a stored retention to the range Settings offers. Anything unusable becomes the default.
    static func retention(_ stored: Int?) -> Int {
        guard let stored else { return LuskoNightlyBackupDefaults.defaultRetention }
        return min(max(stored, LuskoNightlyBackupDefaults.retentionRange.lowerBound),
                   LuskoNightlyBackupDefaults.retentionRange.upperBound)
    }

    /// The backup names retention removes: every one of ours beyond the newest `keep`.
    /// `protecting` is never removed, even when its name sorts old (a clock set back).
    static func filesToPrune(names: [String], keep: Int, protecting: String? = nil) -> [String] {
        let kept = max(keep, 1)
        var removable = names.filter(isBackupName).sorted(by: >).dropFirst(kept).map { $0 }
        if let protecting { removable.removeAll { $0 == protecting } }
        return removable
    }

    // MARK: Schedule

    /// Whether a backup should start now: once per calendar day, at or after `earliestHour`.
    /// A day's attempt counts even when it failed, so a broken folder is reported rather than
    /// retried every half hour. A backup missed while the app was closed runs on the first
    /// check after the next `earliestHour` (the next launch, typically).
    static func isDue(now: Date, lastAttempt: Date?, calendar: Calendar = .current) -> Bool {
        guard calendar.component(.hour, from: now) >= earliestHour else { return false }
        guard let lastAttempt else { return true }
        // Any other day, including one a clock set back has put in the future, is due.
        return !calendar.isDate(lastAttempt, inSameDayAs: now)
    }

    // MARK: Write

    /// Writes `data` as `name` in `folder` and then applies retention. The file is written
    /// atomically and made owner-only before anything is removed, so an older backup is
    /// never pruned on the strength of a write that did not land.
    static func write(_ data: Data, named name: String, in folder: URL, keep: Int,
                      fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        let target = folder.appendingPathComponent(name)
        try data.write(to: target, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let names = try fileManager.contentsOfDirectory(atPath: folder.path)
        for stale in filesToPrune(names: names, keep: keep, protecting: name) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(stale))
        }
    }
}
