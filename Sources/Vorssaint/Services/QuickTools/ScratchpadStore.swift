// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A failed read must never authorize a later autosave or migration cleanup.
struct ScratchpadStore {
    let directoryURL: URL?
    let defaults: UserDefaults
    private(set) var lastSavedDocument: ScratchpadDocument?
    private var canSave = false
    /// Where the one-time pre-rich copy goes. Replaceable so a test can make it fail.
    var backupWriter: (Data, URL) -> Bool = { data, url in PrivateFileStore.write(data, to: url) }

    static let preRichBackupName = "Scratchpad.pre-rich.json"

    init(directoryURL: URL?, defaults: UserDefaults) {
        self.directoryURL = directoryURL
        self.defaults = defaults
    }

    mutating func load(defaultName: String,
                       retention: ScratchpadRetention,
                       now: Date) throws -> ScratchpadDocument {
        canSave = false
        lastSavedDocument = nil
        guard let directoryURL else { throw CocoaError(.fileReadUnknown) }
        let url = directoryURL.appendingPathComponent("Scratchpad.json")
        let legacyURL = directoryURL.appendingPathComponent("Scratchpad.txt")
        let storedData = try Self.readIfPresent(at: url)
        let preference = defaults.object(forKey: DefaultsKey.scratchpadDocument)
        let decoded: ScratchpadDocument
        var migratedLegacyFile = false

        if let storedData {
            decoded = try JSONDecoder().decode(ScratchpadDocument.self, from: storedData)
            lastSavedDocument = decoded
        } else if let preference {
            guard let data = preference as? Data else { throw CocoaError(.fileReadCorruptFile) }
            decoded = try JSONDecoder().decode(ScratchpadDocument.self, from: data)
        } else if let data = try Self.readIfPresent(at: legacyURL) {
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: legacyURL.path)
            decoded = .initial(defaultName: defaultName, text: text,
                               modifiedAt: attributes[.modificationDate] as? Date)
            migratedLegacyFile = true
        } else {
            decoded = .initial(defaultName: defaultName)
        }

        var loaded = decoded.sanitized(defaultName: defaultName)
        loaded.applyRetention(retention, now: now)
        canSave = true
        if save(loaded) {
            if preference != nil { defaults.removeObject(forKey: DefaultsKey.scratchpadDocument) }
            if migratedLegacyFile { try? FileManager.default.removeItem(at: legacyURL) }
        }
        // Text set to clear itself must not live on in the pre-rich copies, not
        // even in one this very save just made (a copy is as old as its words).
        pruneBackups(olderThan: retention.maxIdleInterval, now: now, in: directoryURL)
        return loaded
    }

    @discardableResult
    mutating func save(_ document: ScratchpadDocument) -> Bool {
        guard canSave else { return false }
        if document == lastSavedDocument { return true }
        guard let directoryURL, let data = document.encoded() else { return false }
        let url = directoryURL.appendingPathComponent("Scratchpad.json")
        guard PrivateFileStore.createDirectory(at: directoryURL),
              backUpBeforeFirstRichSave(document, directory: directoryURL, file: url),
              PrivateFileStore.write(data, to: url),
              (try? Data(contentsOf: url)) == data else { return false }
        lastSavedDocument = document
        return true
    }

    /// The first time this build writes over a file that has no rich content
    /// (any save: even picking another tab rewrites it), and any later save that
    /// adds rich content to such a file, keeps an exact, owner-only copy of the
    /// file first (`Scratchpad.pre-rich.json` the first time),
    /// reads it back and compares the bytes. False means the save must not go
    /// ahead: the original is then the only copy, and it stays untouched. An
    /// existing genuine backup is never overwritten.
    private func backUpBeforeFirstRichSave(_ document: ScratchpadDocument, directory: URL, file: URL) -> Bool {
        let addsRich = document.pads.contains(where: { $0.rich != nil })
        let original: Data
        do {
            guard let data = try Self.readIfPresent(at: file) else { return true }  // nothing to lose
            original = data
        } catch {
            return false
        }
        if Self.fileHasRichField(original) { return true }
        var backup = directory.appendingPathComponent(Self.preRichBackupName)
        // With the true original already kept, only a save that brings rich back
        // needs another copy (of what Markdown mode has made of the file since).
        if Self.exists(backup), !addsRich { return true }
        if Self.exists(backup) {
            // The copy already kept is enough only when it is this very file. A
            // note edited in Markdown since then is newer than that copy, so it
            // goes to a backup of its own. Anything else by that name is left alone.
            if let earlier = try? Data(contentsOf: backup), earlier == original { return true }
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            repeat {
                backup = directory.appendingPathComponent(
                    "Scratchpad.pre-rich-\(stamp)-\(UUID().uuidString.prefix(8)).json")
            } while Self.exists(backup)
        }
        guard backupWriter(original, backup), (try? Data(contentsOf: backup)) == original else { return false }
        let permissions = (try? FileManager.default.attributesOfItem(atPath: backup.path))?[.posixPermissions] as? Int
        guard permissions == 0o600 else { return false }
        // The copy is as old as its words, so a retention window judges it by them.
        if let edited = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date {
            try? FileManager.default.setAttributes([.modificationDate: edited], ofItemAtPath: backup.path)
        }
        if backup.lastPathComponent != Self.preRichBackupName { keepNewestStampedBackups(in: directory, keeping: backup) }
        return true
    }

    /// How many timestamped pre-rich copies are kept; the one just written is always one.
    static let stampedBackupsKept = 3

    private static func isOurBackup(_ name: String) -> Bool {
        name == preRichBackupName || (name.hasPrefix("Scratchpad.pre-rich-") && name.hasSuffix(".json"))
    }

    private static func isStampedBackup(_ name: String) -> Bool { name != preRichBackupName && isOurBackup(name) }

    private func backupFiles(in directory: URL, where matches: (String) -> Bool) -> [(url: URL, date: Date)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter(matches).compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let date = attributes[.modificationDate] as? Date else { return nil }
            return (url, date)
        }
    }

    /// Deletes older timestamped copies beyond the newest few, never the one just written.
    private func keepNewestStampedBackups(in directory: URL, keeping justWritten: URL) {
        let newest = backupFiles(in: directory, where: Self.isStampedBackup)
            .sorted { ($0.date, $0.url.lastPathComponent) > ($1.date, $1.url.lastPathComponent) }
        var kept = 1
        for file in newest {
            if file.url.lastPathComponent == justWritten.lastPathComponent { continue }
            if kept < Self.stampedBackupsKept { kept += 1; continue }
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    /// With retention on, copies not modified within the window are deleted.
    private func pruneBackups(olderThan window: TimeInterval?, now: Date, in directory: URL) {
        guard let window else { return }
        for file in backupFiles(in: directory, where: Self.isOurBackup) where now.timeIntervalSince(file.date) > window {
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// A readable Scratchpad.json from before rich text: pads, none with a rich member.
    static func isPreRichCopy(_ data: Data) -> Bool {
        guard let document = try? JSONDecoder().decode(ScratchpadDocument.self, from: data),
              !document.pads.isEmpty else { return false }
        return !fileHasRichField(data)
    }

    /// Whether any pad in a stored Scratchpad.json already has a `rich` member,
    /// readable or not.
    static func fileHasRichField(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pads = object["pads"] as? [[String: Any]] else { return false }
        return pads.contains { $0["rich"] != nil }
    }

    private static func readIfPresent(at url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
