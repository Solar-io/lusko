// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Lusko half of a settings backup. Upstream's backup (SettingsBackup /
// SettingsBackupSupport) carries its own preferences; this adds what Lusko
// keeps itself: its `mixer*` preference keys and the small configuration files in
// its Application Support folder. The extras ride in the same plist under their
// own top-level keys, so an older file (no extras) still imports and leaves
// Lusko's data alone, and an older build ignores the keys it does not know.
//
// Nothing here depends on the bundle identifier that wrote the file: defaults
// are keyed by name only, and files are stored relative to the container, which
// the importing build resolves for itself (LuskoConfigPaths.containerURL).
//
// Format versions: 1 carried the Lusko preferences and the config, profile and
// prompt files. 2 adds the clipboard history (text entries only) and the
// scratchpad; JotCalc's sheets ride in it too (LuskoJotCalcBackup), and meeting notes and transcripts (not audio). `migrations` brings any older payload up to the current version
// before it is read, so an old export still imports.
//
// NEVER in the file: Keychain secrets (they are not read at all), one-time code
// accounts (their secrets live in the Keychain), model files, caches, screenshot
// and recording media, the Filer index, share links with their delete tokens,
// clipboard images and files, Desk setups' window titles, and anything a secret-looking name flags.

import Foundation

enum LuskoSettingsBundle {
    static let extrasVersionKey = "mixerExtrasVersion"
    static let defaultsKey = "mixerDefaults"
    static let filesKey = "mixerFiles"
    static let extrasVersion = 2

    /// The clipboard history can legitimately reach its own encoded cap, so a file
    /// is allowed that much. A file over a limit is left out of the export, so the
    /// limits are the largest that data can reach, not a cap on what users keep.
    static let maxFileBytes = ClipboardHistoryEditing.maxEncodedHistoryBytes
    static let maxTotalBytes = 128_000_000

    /// Brings a payload written at version `n` to `n + 1`. Add a step whenever the
    /// format changes; an export from any older version then imports unchanged.
    /// Version 1 had no clipboard or scratchpad. A version 1 file just lacks those
    /// files, so its step changes nothing.
    private static let migrations: [Int: ([String: Any]) -> [String: Any]] = [
        1: { $0 },
    ]

    /// The payload at `extrasVersion`, or nil when its version is missing, not a
    /// number, or newer than this build (a file from the future is ignored whole).
    static func migrated(_ payload: [String: Any]) -> [String: Any]? {
        guard var version = payload[extrasVersionKey] as? Int, version >= 1, version <= extrasVersion else {
            return nil
        }
        var result = payload
        while version < extrasVersion {
            guard let step = migrations[version] else { return nil }
            result = step(result)
            version += 1
        }
        result[extrasVersionKey] = extrasVersion
        return result
    }

    /// Per-file rules applied when a file is exported and again when one is imported.
    /// A file that cannot be sanitized is not carried.
    private static let sanitizers: [String: (Data) -> Data?] = [
        "ClipboardHistory.json": LuskoBackupData.portableClipboardHistory,
        LuskoBackupData.collectionsPath: LuskoBackupData.portableCollections,
        "desk-setups.json": LuskoDeskSetupsStore.portable,
        LuskoJotCalcBackup.mirrorPath: LuskoJotCalcBackup.portable,
    ]

    /// Restores that combine the file in the backup with this Mac's copy of it.
    private static let restoreMergers: [String: (_ restored: Data, _ local: Data?) -> Data] = [
        "ClipboardHistory.json": LuskoBackupData.restoredClipboardHistory,
        "desk-setups.json": LuskoDeskSetupsStore.restored,
        LuskoJotCalcBackup.mirrorPath: LuskoJotCalcBackup.restoredMirror,
    ]

    private static func sanitize(_ relative: String, _ data: Data) -> Data? {
        guard let sanitizer = sanitizers[relative] else { return data }
        return sanitizer(data)
    }

    struct Extras: Equatable {
        var defaults: [String: PlistBox] = [:]
        var files: [String: Data] = [:]
        var isEmpty: Bool { defaults.isEmpty && files.isEmpty }
    }

    /// Wraps a property-list value so `Extras` can be Equatable in tests.
    struct PlistBox: Equatable {
        let value: Any
        static func == (lhs: PlistBox, rhs: PlistBox) -> Bool {
            (lhs.value as AnyObject).isEqual(rhs.value as AnyObject)
        }
    }

    // MARK: Preferences

    /// Keys that look like one Mac's own state rather than a setting.
    private static let machineStateKeys = Set<String>([
        "mixer.update.lastCheck", "mixer.whatsNew.seenBuild", "mixer.launcherCleanup.done", "mixer.update.clearedOldDownloads",
        "mixer.launchers.directory", "mixer.flash.backupFolder", "mixer.writer.pausedUntil",
    ] + LuskoOTPDefaults.backupExcluded + LuskoNightlyBackupDefaults.machineState)  // the OTP lock: an imported backup must never switch it off or lengthen it
    private static let machineWords = ["bookmark", "folder", "directory", "path", "lastcheck", "pauseduntil"]
    private static let secretWords = ["apikey", "api_key", "secret", "password", "passphrase", "credential",
                                      "accesstoken", "authtoken", "bearer", "privatekey"]

    static func looksSecret(_ name: String) -> Bool {
        let lower = name.lowercased()
        return secretWords.contains { lower.contains($0) } || lower == "token" || lower.hasSuffix(".token")
    }

    /// Whether a preference key belongs in the Lusko half of a backup.
    static func includesDefaultsKey(_ key: String) -> Bool {
        guard key.hasPrefix("mixer"), !machineStateKeys.contains(key), !looksSecret(key) else { return false }
        // Hard rule, on export AND import: this Mac's approval of launcher items is never carried
        // by a file, or an imported backup could approve its own scripts and skip the question.
        guard key != DefaultsKey.luskoLauncherApprovals else { return false }
        let lower = key.lowercased()
        if machineWords.contains(where: { lower.contains($0) }) { return false }
        // Upstream's own set is handled (and filtered) by SettingsBackupSupport.
        return !SettingsBackupSupport.exportKeys().contains(key)
    }

    /// The Lusko preferences in `domain`, ready for a property list.
    static func exportedDefaults(from domain: [String: Any]) -> [String: Any] {
        domain.filter { includesDefaultsKey($0.key) && isPlistValue($0.value) }
    }

    private static func isPlistValue(_ value: Any) -> Bool {
        PropertyListSerialization.propertyList(value, isValidFor: .xml)
    }

    // MARK: Files

    /// Exact files and directory prefixes, relative to the container. Only
    /// `.json` files are taken from the prefixes.
    private static let exactFiles: Set<String> = [
        "config.json", "agent-prices.json", "writer/profile-bindings.json", "writer/dictionary.json",
        "ClipboardHistory.json", "Scratchpad.json",  // version 2: sanitized by `sanitizers`
        "desk-setups.json",
        LuskoBackupData.collectionsPath,  // Clipboard collections, text items only
        LuskoJotCalcBackup.mirrorPath,  // JotCalc's sheets, as a JotCalc backup file
    ]
    private static let filePrefixes = ["filer/prompts/", "writer/profiles/"]

    private static let meetingFiles: Set<String> = [
        "meeting.json", LuskoMeetingTranscript.fileName, LuskoMeetingNotes.fileName,
    ]

    /// Where the meetings are. They live in "Lusko" beside the container, not inside it.
    static func meetingsRoot(container: URL) -> URL {
        container.deletingLastPathComponent().appendingPathComponent("Lusko/Meetings", isDirectory: true)
    }

    /// The file on this Mac that a backup's relative path stands for.
    private static func location(_ relative: String, container: URL) -> URL {
        guard relative.hasPrefix("meetings/") else { return container.appendingPathComponent(relative) }
        return meetingsRoot(container: container).appendingPathComponent(String(relative.dropFirst("meetings/".count)))
    }

    static func isIncludedFile(_ relative: String) -> Bool {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.hasPrefix("/"), !parts.contains(""), !parts.contains("."), !parts.contains("..") else { return false }
        if exactFiles.contains(relative) { return true }
        // One meeting's text: meetings/<id>/<name>. Its audio never travels.
        if parts.first == "meetings" {
            return parts.count == 3 && LuskoMeetingStore.isCreatedID(String(parts[1])) && meetingFiles.contains(String(parts[2]))
        }
        return relative.hasSuffix(".json") && filePrefixes.contains { relative.hasPrefix($0) }
    }

    /// JSON members removed wherever they appear: credentials (same test as
    /// preference keys, plus any name ending in "token"), and per-Mac trust
    /// state. A provider's consent and its claude binary path must be granted
    /// again on the importing Mac, so a crafted file can't pre-approve an
    /// endpoint or point the app at a different executable.
    private static let strippedMembers: Set<String> = ["authorization", "consentedat", "consentedendpoint", "sendimages", "claudepath"]

    static func isStrippedMember(_ name: String) -> Bool {
        let lower = name.lowercased()
        return looksSecret(name) || lower.hasSuffix("token") || strippedMembers.contains(lower)
    }

    /// Parses `data` as JSON and removes credential members. nil when it is not
    /// JSON at all, so a corrupt file is never carried or restored.
    static func scrubbedJSON(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        var removed = false
        let cleaned = scrub(object, removed: &removed)
        guard removed else { return data }
        return try? JSONSerialization.data(withJSONObject: cleaned, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    }

    private static func scrub(_ value: Any, removed: inout Bool) -> Any {
        if let dictionary = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, member) in dictionary {
                if isStrippedMember(key) { removed = true; continue }
                out[key] = scrub(member, removed: &removed)
            }
            return out
        }
        if let array = value as? [Any] { return array.map { scrub($0, removed: &removed) } }
        return value
    }

    /// Reads the included files under `container`. Missing, oversized or
    /// non-JSON files are skipped; symlinks are never followed.
    static func exportedFiles(container: URL, fileManager: FileManager = .default) -> [String: Data] {
        var found: [String: Data] = [:]
        var total = 0
        var candidates = Array(exactFiles)
        let rootPath = container.resolvingSymlinksInPath().path  // the enumerator reports resolved paths (/private/var vs /var)
        for prefix in filePrefixes {
            let dir = container.appendingPathComponent(String(prefix.dropLast()), isDirectory: true)
            guard let walker = fileManager.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker {
                let resolved = url.resolvingSymlinksInPath().path
                guard resolved.hasPrefix(rootPath + "/") else { continue }
                let relative = String(resolved.dropFirst(rootPath.count + 1))
                if isIncludedFile(relative) { candidates.append(relative) }
            }
        }
        let meetings = meetingsRoot(container: container)
        for id in (try? fileManager.contentsOfDirectory(atPath: meetings.path)) ?? [] {
            // A linked folder could point anywhere, so only real ones are read.
            let type = (try? fileManager.attributesOfItem(atPath: meetings.appendingPathComponent(id).path))?[.type]
            guard type as? FileAttributeType == .typeDirectory else { continue }
            candidates += meetingFiles.map { "meetings/\(id)/\($0)" }.filter(isIncludedFile)
        }
        // Meetings go last, so a large history of them can never crowd settings out of the size limit.
        for relative in candidates.sorted(by: { ($0.hasPrefix("meetings/") ? 1 : 0, $0) < ($1.hasPrefix("meetings/") ? 1 : 0, $1) }) {
            let url = location(relative, container: container)
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= maxFileBytes,
                  let data = try? Data(contentsOf: url),
                  let scrubbed = scrubbedJSON(data),
                  let clean = sanitize(relative, scrubbed),
                  total + clean.count <= maxTotalBytes
            else { continue }
            total += clean.count
            found[relative] = clean
        }
        return found
    }

    // MARK: File format

    /// Adds the Lusko half to a payload built by `SettingsBackupSupport.payload`.
    static func addExtras(to payload: [String: Any], domain: [String: Any], container: URL) -> [String: Any] {
        var result = payload
        result[extrasVersionKey] = extrasVersion
        result[defaultsKey] = exportedDefaults(from: domain)
        result[filesKey] = exportedFiles(container: container)
        return result
    }

    /// The Lusko half of an incoming payload, re-checked against the same rules
    /// as an export so a hand-edited or future file cannot write outside them.
    /// Empty when the file has no (or an unsupported) Lusko half.
    static func extras(from payload: [String: Any]) -> Extras {
        guard let payload = migrated(payload) else { return Extras() }
        var extras = Extras()
        if let defaults = payload[defaultsKey] as? [String: Any] {
            for (key, value) in defaults where includesDefaultsKey(key) && isPlistValue(value) {
                extras.defaults[key] = PlistBox(value: value)
            }
        }
        if let files = payload[filesKey] as? [String: Data] {
            var total = 0
            for (relative, data) in files.sorted(by: { $0.key < $1.key })
            where isIncludedFile(relative) && data.count <= maxFileBytes && total + data.count <= maxTotalBytes {
                guard let scrubbed = scrubbedJSON(data), let clean = sanitize(relative, scrubbed) else { continue }
                total += clean.count
                extras.files[relative] = clean
            }
        }
        dropForeignMeetings(&extras.files)
        return extras
    }

    /// Removes every file of a meeting whose meeting.json is missing, unreadable or names another id than its
    /// folder: the app would later write and delete by that id.
    private static func dropForeignMeetings(_ files: inout [String: Data]) {
        for relative in files.keys where relative.hasPrefix("meetings/") {
            let id = String(relative.split(separator: "/")[1])
            let header = files["meetings/\(id)/meeting.json"]
                .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            if header?["id"] as? String != id { files[relative] = nil }
        }
    }

    // MARK: Apply

    /// Writes the extras. Local files that are about to be replaced are copied
    /// to `settings-import-backup/<stamp>/` first, and every file is written
    /// atomically, so a failure part-way never leaves a half-written file.
    /// Throws before changing preferences if any file cannot be written.
    static func apply(_ extras: Extras, to defaults: UserDefaults, domainName: String?, container: URL,
                      now: Date = Date(), fileManager: FileManager = .default) throws {
        guard !extras.isEmpty else { return }
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        let safety = container.appendingPathComponent("settings-import-backup", isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)
        for (relative, data) in extras.files.sorted(by: { $0.key < $1.key }) {
            // The store owns collections.json and rewrites it from its database, so restored collections
            // wait beside it until the Clipboard Organizer next starts and takes them in.
            let destination = relative == LuskoBackupData.collectionsPath ? LuskoBackupData.pendingCollectionsPath : relative
            let target = location(destination, container: container)
            let isMeeting = relative.hasPrefix("meetings/")
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                            attributes: isMeeting ? [.posixPermissions: 0o700] : nil)
            let exists = fileManager.fileExists(atPath: target.path)
            let local = exists ? try? Data(contentsOf: target) : nil
            if exists {
                let copy = safety.appendingPathComponent(relative)
                try fileManager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: copy.path) { try fileManager.removeItem(at: copy) }
                try fileManager.copyItem(at: target, to: copy)
            }
            let restored = restoreMergers[relative]?(data, local) ?? data
            try restored.write(to: target, options: .atomic)
            // Meetings are readable by this user only, restored ones included.
            if isMeeting { try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path) }
        }
        // JotCalc's sheets also have to reach its own storage, the next time it is shown.
        if let sheets = extras.files[LuskoJotCalcBackup.mirrorPath] {
            try LuskoJotCalcBackup.queueRestore(sheets, container: container)
            NotificationCenter.default.post(name: LuskoJotCalcBackup.didQueueRestore, object: nil)
        }
        if !extras.defaults.isEmpty {
            let current = domainName.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
            for key in current.keys where includesDefaultsKey(key) { defaults.removeObject(forKey: key) }
            for (key, box) in extras.defaults { defaults.set(box.value, forKey: key) }
        }
    }
}
