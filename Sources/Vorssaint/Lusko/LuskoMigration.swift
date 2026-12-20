// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Part of the same combined work as the rest of this tree, and therefore under
// the same licence. See LICENSE and docs/plans/VORSSAINT_BASE.md §5.

import Foundation
import Security

/// One-time move of a Mixer install's data to the Lusko identity (docs/mixer/BRANDING.md §9).
///
/// The bundle id went from `cloud.noet.mixer[.dev]` to `cloud.noet.lusko[.dev]`, and the Application
/// Support folder, the preferences domain and the Keychain service names all key off it, so a user
/// who opens Lusko for the first time would otherwise see an empty app. This runs once, before the
/// app reads anything, and copies the old state across.
///
/// The rules, each pinned by `Tests/LuskoMigrationTests.swift`:
///
/// - Nothing is ever deleted or changed in the old locations. The old Mixer keeps working.
/// - The Application Support folder is copied only when the new one does not exist and the old one
///   does. The copy goes to a `.migrating` sibling and is renamed into place, so a half-copied
///   folder never looks like a finished one. `clonefile(2)` first (instant, and no extra space on
///   APFS: the 8.9 GB writer models are shared), then a walk that skips sockets and pipes.
/// - Preferences are imported only when the new domain is empty.
/// - Keychain items are copied only when the new service does not hold that account, and only once
///   (a marker in the new domain), so signing out of an account is not undone at the next launch.
/// - It never throws and never blocks launch: every failure lands in the returned report.
///
/// Not migrated, and it cannot be: TCC grants (camera, microphone, screen, accessibility) and the
/// login item are per bundle id, so Lusko asks for them again.
enum LuskoMigration {
    static let currentPrefix = "cloud.noet.lusko"
    static let legacyPrefix = "cloud.noet.mixer"
    /// The Keychain services that hang off a bundle id (`LuskoCloudVariant.keychainService`,
    /// `LuskoAIKeychainSpec`, `LuskoMegaKeychainSpec`).
    static let keychainServiceSuffixes = [".cloud", ".ai", ".mega"]
    static let keychainDoneKey = "lusko.migration.keychainDone"

    /// The legacy twin of `current`: `cloud.noet.lusko` -> `cloud.noet.mixer`, and the same for
    /// `.dev` and any other suffix. nil for an id that is not a Lusko one.
    static func legacyBundleID(for current: String) -> String? {
        guard current == currentPrefix || current.hasPrefix(currentPrefix + ".") else { return nil }
        return legacyPrefix + current.dropFirst(currentPrefix.count)
    }

    /// Every id a Mixer build could have carried; for code that must still recognise old state.
    static let legacyBundleIDs: Set<String> = [legacyPrefix, legacyPrefix + ".dev"]

    struct Report: Equatable {
        var legacyID: String?
        var supportCopied = false
        var defaultsImported = false
        var keychainItemsCopied = 0
        var errors: [String] = []
    }

    // MARK: - Launch entry point

    /// Called first thing in `main.swift`. Never throws.
    static func runAtLaunch() {
        guard let id = Bundle.main.bundleIdentifier, legacyBundleID(for: id) != nil else { return }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let report = migrate(currentID: id, supportRoot: support, defaults: UserDefaults.standard,
                             keychain: LuskoSecKeychain(),
                             includeKeychain: !isShellRun(CommandLine.arguments))
        guard report.supportCopied || report.defaultsImported || report.keychainItemsCopied > 0 || !report.errors.isEmpty
        else { return }
        let line = "Lusko migration from \(report.legacyID ?? "-"): support=\(report.supportCopied) "
            + "defaults=\(report.defaultsImported) keychain=\(report.keychainItemsCopied) errors=\(report.errors)"
        NSLog("%@", line)
    }

    /// True when the app was started from a shell with a `--flag` (`--processes-dump`, `--selftest`, `--writer-check` …).
    /// The keychain step is left to the next normal launch then: reading the old app's items can wait on a macOS
    /// keychain prompt that nobody at a shell (or an agent with a locked keychain) can answer, which froze those commands.
    static func isShellRun(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0.hasPrefix("--") }
    }

    // MARK: - The migration

    /// Runs every step; each is independent, so one failing does not stop the others.
    @discardableResult
    static func migrate(currentID: String,
                        supportRoot: URL,
                        defaults: LuskoDefaultsStoring,
                        keychain: LuskoKeychainMigrating,
                        includeKeychain: Bool = true,
                        copyTree: (URL, URL) throws -> Void = LuskoMigration.cloneOrCopyTree) -> Report {
        var report = Report()
        guard let legacyID = legacyBundleID(for: currentID) else { return report }
        report.legacyID = legacyID

        do {
            report.supportCopied = try migrateSupport(legacyID: legacyID, currentID: currentID,
                                                       supportRoot: supportRoot, copyTree: copyTree)
        } catch {
            report.errors.append("support: \(error)")
        }

        // Preferences after the folder: values that name the old folder are rewritten to the new one.
        report.defaultsImported = migrateDefaults(legacyID: legacyID, currentID: currentID, defaults: defaults)

        guard includeKeychain else { return report }
        let keychainResult = migrateKeychain(legacyID: legacyID, currentID: currentID,
                                             keychain: keychain, defaults: defaults)
        report.keychainItemsCopied = keychainResult.copied
        report.errors.append(contentsOf: keychainResult.errors)
        return report
    }

    // MARK: Application Support

    static func migrateSupport(legacyID: String, currentID: String, supportRoot: URL,
                               copyTree: (URL, URL) throws -> Void) throws -> Bool {
        let fm = FileManager.default
        let old = supportRoot.appendingPathComponent(legacyID, isDirectory: true)
        let new = supportRoot.appendingPathComponent(currentID, isDirectory: true)
        guard exists(old.path), !exists(new.path) else { return false }

        let staging = supportRoot.appendingPathComponent(currentID + ".migrating", isDirectory: true)
        // A previous run that died mid-copy left this behind. It is ours and incomplete.
        if exists(staging.path) { try fm.removeItem(at: staging) }
        do {
            try copyTree(old, staging)
            try fm.moveItem(at: staging, to: new)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return true
    }

    /// `fileExists` follows symlinks; a dangling link must still count as "something is there".
    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// clonefile(2) for the whole tree; if that is refused (another volume, a socket in the tree),
    /// a walk that clones or copies file by file and skips what cannot be copied.
    static func cloneOrCopyTree(from source: URL, to destination: URL) throws {
        if clonefile(source.path, destination.path, 0) == 0 {
            pruneRuntimeFiles(in: destination)
            return
        }
        try? FileManager.default.removeItem(at: destination)
        try walkCopy(from: source, to: destination)
    }

    /// A clone carries sockets and pipes along; they are runtime state of the old process, not data.
    static func pruneRuntimeFiles(in directory: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names {
            let url = directory.appendingPathComponent(name)
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: pruneRuntimeFiles(in: url)
            case S_IFREG, S_IFLNK: continue
            default: try? fm.removeItem(at: url)
            }
        }
    }

    static func walkCopy(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) {
            let from = source.appendingPathComponent(name)
            let to = destination.appendingPathComponent(name)
            var info = stat()
            guard lstat(from.path, &info) == 0 else { continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                try walkCopy(from: from, to: to)
            case S_IFREG:
                // COPYFILE_CLONE: a clone where the volume allows it, a byte copy otherwise.
                let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE)
                if copyfile(from.path, to.path, nil, flags) != 0 {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                                  userInfo: [NSLocalizedDescriptionKey: "copy of \(from.path) failed"])
                }
            case S_IFLNK:
                let target = try fm.destinationOfSymbolicLink(atPath: from.path)
                try fm.createSymbolicLink(atPath: to.path, withDestinationPath: target)
            default:
                continue  // socket, pipe, device: runtime state, recreated by the app
            }
        }
    }

    // MARK: Preferences

    static func migrateDefaults(legacyID: String, currentID: String, defaults: LuskoDefaultsStoring) -> Bool {
        guard let old = defaults.persistentDomain(forName: legacyID), !old.isEmpty else { return false }
        if let existing = defaults.persistentDomain(forName: currentID), !existing.isEmpty { return false }
        var imported: [String: Any] = [:]
        for (key, value) in old {
            if let text = value as? String, text.contains("/" + legacyID) {
                imported[key] = text.replacingOccurrences(of: "/" + legacyID, with: "/" + currentID)
            } else {
                imported[key] = value
            }
        }
        defaults.setPersistentDomain(imported, forName: currentID)
        return true
    }

    // MARK: Keychain

    static func migrateKeychain(legacyID: String, currentID: String, keychain: LuskoKeychainMigrating,
                                defaults: LuskoDefaultsStoring) -> (copied: Int, errors: [String]) {
        if let domain = defaults.persistentDomain(forName: currentID), domain[keychainDoneKey] as? Bool == true {
            return (0, [])
        }
        var copied = 0
        var errors: [String] = []
        var retryLater = false
        for suffix in keychainServiceSuffixes {
            let oldService = legacyID + suffix
            let newService = currentID + suffix
            let accounts: [String]
            do { accounts = try keychain.accounts(service: oldService) } catch {
                errors.append("keychain list \(oldService): \(error)")
                retryLater = true
                continue
            }
            for account in accounts {
                do {
                    if try keychain.exists(service: newService, account: account) { continue }
                    guard let item = try keychain.read(service: oldService, account: account) else { continue }
                    try keychain.add(service: newService, account: account,
                                     label: item.label?.replacingOccurrences(of: "Mixer", with: "Lusko"), data: item.data)
                    copied += 1
                } catch {
                    errors.append("keychain \(oldService)/\(account): \(error)")
                    if (error as? LuskoMigrationKeychainError)?.status == errSecInteractionNotAllowed { retryLater = true }
                }
            }
        }
        if !retryLater {
            var domain = defaults.persistentDomain(forName: currentID) ?? [:]
            domain[keychainDoneKey] = true
            defaults.setPersistentDomain(domain, forName: currentID)
        }
        return (copied, errors)
    }
}

/// `UserDefaults`' persistent-domain calls, so the tests can use their own suite.
protocol LuskoDefaultsStoring {
    func persistentDomain(forName domainName: String) -> [String: Any]?
    func setPersistentDomain(_ domain: [String: Any], forName domainName: String)
}

extension UserDefaults: LuskoDefaultsStoring {}

struct LuskoMigrationKeychainError: Error { let status: OSStatus }

protocol LuskoKeychainMigrating {
    /// The accounts stored under `service`. An attributes-only query: it never prompts.
    func accounts(service: String) throws -> [String]
    func exists(service: String, account: String) throws -> Bool
    /// The secret. Another app's item prompts the user once; a refusal throws.
    func read(service: String, account: String) throws -> (data: Data, label: String?)?
    func add(service: String, account: String, label: String?, data: Data) throws
}

/// The login keychain, generic passwords, `synchronizable false`: the same shape the three
/// Keychain specs write.
struct LuskoSecKeychain: LuskoKeychainMigrating {
    private func base(_ service: String, _ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    func accounts(service: String) throws -> [String] {
        var query = base(service)
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw LuskoMigrationKeychainError(status: status) }
        let rows = (result as? [[String: Any]]) ?? []
        return rows.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func exists(service: String, account: String) throws -> Bool {
        var query = base(service, account)
        query[kSecReturnAttributes as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw LuskoMigrationKeychainError(status: status) }
        return true
    }

    func read(service: String, account: String) throws -> (data: Data, label: String?)? {
        var query = base(service, account)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let row = result as? [String: Any],
              let data = row[kSecValueData as String] as? Data
        else { throw LuskoMigrationKeychainError(status: status) }
        return (data, row[kSecAttrLabel as String] as? String)
    }

    func add(service: String, account: String, label: String?, data: Data) throws {
        var item = base(service, account)
        item[kSecValueData as String] = data
        if let label { item[kSecAttrLabel as String] = label }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw LuskoMigrationKeychainError(status: status) }
    }
}
