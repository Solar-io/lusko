// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. `config.json` -> `extras["cloudMount"]` (docs/lusko/
// WPH-CLOUD-MOUNT.md §7.3). The same arrangement as Capture+ (WPG §4.8): no edit
// to `LuskoConfigDocument`, which keeps unknown top-level keys verbatim, and this
// codec does the same one level down.
//
// TEST-LINKED and PURE (Foundation only).
//
// ROUND TRIP. Entries are kept in FILE ORDER as `.account` or `.raw`. A `.raw`
// entry is one this build could not use (bad fields, a duplicate id, the 33rd
// account). It is written back exactly as it was read, so a hand edit or an
// agent's edit survives a save made by Lusko. Unknown keys of the section and of
// each account are written back too.
//
// VERSION. `version` is 1. A newer version is NOT rewritten: this build reads what
// it understands and leaves the whole section byte-for-byte alone.
//
// NEVER A SECRET. Nothing here holds a password, token or key. Secrets live in the
// encrypted rclone config and the Keychain (§6.1).

import Foundation

struct LuskoCloudMountConfig: Equatable, Sendable {
    static let extrasKey = "cloudMount"
    static let currentVersion = 1
    /// Stash's cap (`cloud-config.ts:340`). Accounts past it are kept as `.raw`.
    static let maxAccounts = 32

    enum Entry: Equatable, Sendable {
        case account(LuskoCloudAccount)
        /// Kept verbatim. Not used, and reported in `problems`.
        case raw(LuskoJSONValue)
    }

    /// The `version` read from the file. Written as `currentVersion` on save.
    var version = LuskoCloudMountConfig.currentVersion
    /// The mount root from the file, or nil for the variant default.
    var mountRoot: String?
    /// File order, usable and unusable entries together.
    var entries: [Entry] = []
    /// Keys of the section this build does not know, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]
    /// Set when the file's version is newer than this build. Nothing is written back.
    var isNewerVersion = false
    /// Decode problems, surfaced through `LuskoConfigProblem` (never a crash).
    fileprivate(set) var decodeProblems: [LuskoConfigProblem] = []
    /// The section as read, kept so a newer-version file is not rewritten.
    fileprivate var originalJSON: LuskoJSONValue?

    /// The accounts this build uses, in file order.
    var accounts: [LuskoCloudAccount] {
        entries.compactMap { if case .account(let account) = $0 { return account } else { return nil } }
    }

    func account(id: String) -> LuskoCloudAccount? {
        accounts.first { $0.id == id }
    }

    init() {}

    init(document: LuskoConfigDocument) {
        self.init(json: document.extras[Self.extrasKey])
    }

    private static let knownKeys: Set<String> = ["version", "mountRoot", "accounts"]

    init(json: LuskoJSONValue?) {
        guard let json else { return }
        guard let object = json.objectValue else {
            decodeProblems.append(LuskoConfigProblem(
                scope: Self.extrasKey, severity: .error,
                detail: "must be an object; Cloud Mount is using its defaults and will not overwrite this value"))
            originalJSON = json
            return
        }
        originalJSON = json
        extras = object.filter { !Self.knownKeys.contains($0.key) }

        if let value = object["version"] {
            if let number = value.intValue {
                version = number
            } else {
                decodeProblems.append(LuskoConfigProblem(
                    scope: Self.extrasKey + ".version", severity: .warning,
                    detail: "must be a whole number; using \(Self.currentVersion)"))
            }
        }
        if version > Self.currentVersion {
            isNewerVersion = true
            decodeProblems.append(LuskoConfigProblem(
                scope: Self.extrasKey + ".version", severity: .error,
                detail: "was written by a newer Lusko (version \(version)); Cloud Mount will not change it"))
        }

        if let value = object["mountRoot"] {
            if let text = value.stringValue, Self.isUsableMountRoot(text) {
                mountRoot = text
            } else {
                decodeProblems.append(LuskoConfigProblem(
                    scope: Self.extrasKey + ".mountRoot", severity: .warning,
                    detail: "must start with ~/ or / and must not be the root folder; using the default"))
            }
        }

        var usedIDs = Set<String>()
        var usedNames: [String] = []
        var usableCount = 0
        for (index, item) in (object["accounts"]?.arrayValue ?? []).enumerated() {
            let scope = "\(Self.extrasKey).accounts[\(index)]"
            let decoded = LuskoCloudAccount.decode(item, scope: scope)
            decodeProblems += decoded.problems
            guard var account = decoded.account else {
                entries.append(.raw(item))
                continue
            }
            if usableCount >= Self.maxAccounts {
                decodeProblems.append(LuskoConfigProblem(
                    scope: scope, severity: .error,
                    detail: "Cloud Mount holds at most \(Self.maxAccounts) accounts; this one is kept but not used"))
                entries.append(.raw(item))
                continue
            }
            if usedIDs.contains(account.id) {
                decodeProblems.append(LuskoConfigProblem(
                    scope: scope + ".id", severity: .error,
                    detail: "duplicates an earlier account id; this one is kept but not used"))
                entries.append(.raw(item))
                continue
            }
            let uniqueName = LuskoCloudMountName.resolve(preferred: account.mountName, taken: usedNames)
            if uniqueName != account.mountName {
                decodeProblems.append(LuskoConfigProblem(
                    scope: scope + ".mountName", severity: .warning,
                    detail: "is already used by another account; mounting as \"\(uniqueName)\""))
                account.mountName = uniqueName
            }
            usedIDs.insert(account.id)
            usedNames.append(account.mountName)
            usableCount += 1
            entries.append(.account(account))
        }
    }

    /// `~/...` or an absolute path, and not the root folder itself.
    static func isUsableMountRoot(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("~/") || trimmed.hasPrefix("/") else { return false }
        return trimmed.count > 2 && trimmed != "/"
    }

    /// The `config.json` section for this config. A newer-version section is
    /// returned exactly as it was read.
    func json() -> LuskoJSONValue {
        if isNewerVersion, let originalJSON { return originalJSON }
        var object = extras
        object["version"] = .int(Self.currentVersion)
        if let mountRoot { object["mountRoot"] = .string(mountRoot) }
        object["accounts"] = .array(entries.map { entry in
            switch entry {
            case .account(let account): return account.json()
            case .raw(let value):       return value
            }
        })
        return .object(object)
    }

    /// Writes this section into `document.extras["cloudMount"]`. Other keys untouched.
    func store(into document: inout LuskoConfigDocument) {
        document.extras[Self.extrasKey] = json()
    }

    /// Adds an account. Refused when the id is taken or the cap is reached. The
    /// mount name is made unique first. Returns the account as stored.
    @discardableResult
    mutating func add(_ account: LuskoCloudAccount) throws -> LuskoCloudAccount {
        guard !isNewerVersion else { throw LuskoCloudMountConfigError.newerVersion }
        guard accounts.count < Self.maxAccounts else { throw LuskoCloudMountConfigError.limitReached }
        guard account.id.isEmpty == false, LuskoCloudAccount.isValidID(account.id) else {
            throw LuskoCloudMountConfigError.invalidID
        }
        guard self.account(id: account.id) == nil else { throw LuskoCloudMountConfigError.duplicateID }
        var stored = account
        stored.mountName = LuskoCloudMountName.resolve(preferred: account.mountName,
                                                       taken: accounts.map(\.mountName))
        entries.append(.account(stored))
        return stored
    }

    /// Changes the options of one account in place (H5 Settings). The id, type, label
    /// and creation time are kept whatever `body` does, the cache limit is clamped to
    /// its range, and a new name in Finder is sanitised and made unique against the
    /// OTHER accounts. Returns false when there is no such account or the section is
    /// a newer version this build must not rewrite.
    @discardableResult
    mutating func update(id: String, _ body: (inout LuskoCloudAccountOptions) -> Void) -> Bool {
        guard !isNewerVersion,
              let index = entries.firstIndex(where: {
                  if case .account(let account) = $0 { return account.id == id }
                  return false
              }),
              case .account(var account) = entries[index] else { return false }
        var options = LuskoCloudAccountOptions(account)
        body(&options)
        account.readOnly = options.readOnly
        account.cacheMode = options.cacheMode
        account.cacheMaxGB = min(max(options.cacheMaxGB, LuskoCloudAccount.cacheMaxGBRange.lowerBound),
                                 LuskoCloudAccount.cacheMaxGBRange.upperBound)
        account.mountAtLaunch = options.mountAtLaunch
        if options.mountName != account.mountName {
            let others = accounts.filter { $0.id != id }.map(\.mountName)
            account.mountName = LuskoCloudMountName.resolve(preferred: options.mountName, taken: others)
        }
        entries[index] = .account(account)
        return true
    }

    /// Removes an account by id. Other entries, including `.raw` ones, stay in place.
    mutating func remove(id: String) {
        entries.removeAll { entry in
            if case .account(let account) = entry { return account.id == id }
            return false
        }
    }
}

enum LuskoCloudMountConfigError: Error, Equatable {
    case limitReached
    case duplicateID
    case invalidID
    case newerVersion
}
