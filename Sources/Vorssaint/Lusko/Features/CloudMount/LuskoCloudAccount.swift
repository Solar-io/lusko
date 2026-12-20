// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. One cloud account as `config.json` holds it (docs/lusko/
// WPH-CLOUD-MOUNT.md §7.3). Port of the schema in Stash `app/browser/cloud/
// cloud-config.ts`: id, label, type, writable, created time, at most 32 accounts,
// unknown keys refused there and kept here.
//
// TEST-LINKED and PURE (Foundation only).
//
// NO SECRET is a field here. A key that looks like a credential is not a field and
// the encoder never writes one; `LuskoCloudMountTests` checks the encoded keys.
// Keys the decoder does not know are kept in `extras` and written back verbatim.

import Foundation

/// How much of a mounted account is kept on this Mac.
enum LuskoCloudCacheMode: String, Equatable, Sendable {
    /// Files are cached on this Mac once they are read or written. Rclone `full`.
    case cacheFiles = "full"
    /// Reads are streamed. Writes are still cached first, because a write must
    /// never be lost to a failed upload (§6.5). Rclone `writes`.
    case stream = "stream"

    /// The rclone `vfs_cache_mode` this maps to.
    var vfsCacheMode: String {
        switch self {
        case .cacheFiles: return "full"
        case .stream:     return "writes"
        }
    }
}

struct LuskoCloudAccount: Equatable, Sendable, Identifiable {
    static let maxIDLength = 40
    static let maxLabelLength = 80
    static let cacheMaxGBRange = 1...1024
    static let defaultCacheMaxGB = 5

    /// Lowercase, digits and hyphens, starting with a letter or digit. It is part of
    /// the rclone remote name (`lusko-<id>`) and of the cache directory names.
    var id: String
    var label: String
    var type: LuskoCloudProviderKind
    var readOnly = false
    var cacheMode: LuskoCloudCacheMode = .cacheFiles
    var cacheMaxGB = LuskoCloudAccount.defaultCacheMaxGB
    var mountAtLaunch = false
    /// The folder name under the mount root. Sanitised and collision-free (`LuskoCloudMountName`).
    var mountName: String
    /// ISO-8601, as written when the account was added.
    var createdAt: String = ""
    /// Which source the OAuth client came from. The source label only, never a secret.
    var clientSource: LuskoCloudClientSource?
    /// The user's own non-secret client id, when they entered one under Advanced.
    /// Its secret lives in the encrypted rclone config, never here.
    var oauthClientID: String?
    /// The MEGA account (normalised email) a `.mega` mount serves. Not a secret: the session lives
    /// in the Keychain item Capture+ already uses. nil for every other provider.
    var megaAccount: String?
    /// Keys this build does not know, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]

    /// The rclone remote name for this account (`lusko-<id>`). Stash uses `stash-<id>`.
    var remote: String { "mixer-" + id }

    /// Whether an id is usable as a remote name, a directory name and a state key.
    static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= maxIDLength else { return false }
        return id.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil
    }

    static let knownKeys: Set<String> = [
        "id", "label", "type", "readOnly", "cacheMode", "cacheMaxGB", "mountAtLaunch",
        "mountName", "createdAt", "clientSource", "oauthClientID", "megaAccount",
    ]

    /// Decodes one entry of `accounts`. Returns nil when the entry cannot be used
    /// at all (the caller keeps it verbatim and reports it). Wrong types on
    /// optional fields degrade to the default with a warning, as `LuskoCapturePlusConfig` does.
    static func decode(_ json: LuskoJSONValue, scope: String) -> (account: LuskoCloudAccount?, problems: [LuskoConfigProblem]) {
        guard let object = json.objectValue else {
            return (nil, [LuskoConfigProblem(scope: scope, severity: .error,
                                             detail: "must be an object; this entry is kept but not used")])
        }
        var problems: [LuskoConfigProblem] = []

        guard let id = object["id"]?.stringValue, isValidID(id) else {
            return (nil, [LuskoConfigProblem(scope: scope + ".id", severity: .error,
                                             detail: "must be 1-40 lowercase letters, digits or hyphens; this entry is kept but not used")])
        }
        guard let label = object["label"]?.stringValue,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              label.count <= maxLabelLength else {
            return (nil, [LuskoConfigProblem(scope: scope + ".label", severity: .error,
                                             detail: "must be a non-empty name of at most 80 characters; this entry is kept but not used")])
        }
        guard let typeRaw = object["type"]?.stringValue,
              let type = LuskoCloudProviderKind(rawValue: typeRaw) else {
            return (nil, [LuskoConfigProblem(scope: scope + ".type", severity: .error,
                                             detail: "must be one of \(LuskoCloudProviderKind.allCases.map(\.rawValue).joined(separator: ", ")); this entry is kept but not used")])
        }

        var account = LuskoCloudAccount(
            id: id, label: label, type: type,
            mountName: LuskoCloudMountName.sanitise(
                object["mountName"]?.stringValue ?? label))
        account.extras = object.filter { !knownKeys.contains($0.key) }

        if let value = object["readOnly"] {
            if let flag = value.boolValue { account.readOnly = flag } else {
                problems.append(warning(scope, "readOnly", "must be true or false; using false"))
            }
        }
        if let value = object["cacheMode"] {
            if let raw = value.stringValue, let mode = LuskoCloudCacheMode(rawValue: raw) {
                account.cacheMode = mode
            } else {
                problems.append(warning(scope, "cacheMode", "must be \"full\" or \"stream\"; using \"full\""))
            }
        }
        if let value = object["cacheMaxGB"] {
            if let gigabytes = value.intValue, cacheMaxGBRange.contains(gigabytes) {
                account.cacheMaxGB = gigabytes
            } else {
                problems.append(warning(scope, "cacheMaxGB", "must be a whole number from 1 to 1024; using \(defaultCacheMaxGB)"))
            }
        }
        if let value = object["mountAtLaunch"] {
            if let flag = value.boolValue { account.mountAtLaunch = flag } else {
                problems.append(warning(scope, "mountAtLaunch", "must be true or false; using false"))
            }
        }
        if let value = object["createdAt"] {
            if let text = value.stringValue { account.createdAt = text } else {
                problems.append(warning(scope, "createdAt", "must be a text timestamp; leaving it empty"))
            }
        }
        if let value = object["clientSource"] {
            if let raw = value.stringValue, let source = LuskoCloudClientSource(rawValue: raw) {
                account.clientSource = source
            } else {
                problems.append(warning(scope, "clientSource", "must be \"user\", \"build\" or \"rclone\"; ignoring it"))
            }
        }
        if let value = object["oauthClientID"] {
            if let text = value.stringValue, LuskoCloudBuildClients.isPlausibleClientID(text) {
                account.oauthClientID = text
            } else {
                problems.append(warning(scope, "oauthClientID", "must be a client id with no spaces or quotes; ignoring it"))
            }
        }
        if let value = object["megaAccount"] {
            if let text = value.stringValue, LuskoCloudAccount.isPlausibleMegaAccount(text) {
                account.megaAccount = text
            } else {
                problems.append(warning(scope, "megaAccount", "must be an email address; ignoring it"))
            }
        }
        return (account, problems)
    }

    /// An email-shaped account key: no spaces, one `@`, something on both sides.
    static func isPlausibleMegaAccount(_ text: String) -> Bool {
        text.count <= 254 && text.range(of: #"^[^\s@]+@[^\s@]+$"#, options: .regularExpression) != nil
    }

    /// The `config.json` object for this account. Known keys first, then extras.
    /// Extras never overwrite a known key, because a known key is always written.
    func json() -> LuskoJSONValue {
        var object = extras
        object["id"] = .string(id)
        object["label"] = .string(label)
        object["type"] = .string(type.rawValue)
        object["readOnly"] = .bool(readOnly)
        object["cacheMode"] = .string(cacheMode.rawValue)
        object["cacheMaxGB"] = .int(cacheMaxGB)
        object["mountAtLaunch"] = .bool(mountAtLaunch)
        object["mountName"] = .string(mountName)
        object["createdAt"] = .string(createdAt)
        if let clientSource { object["clientSource"] = .string(clientSource.rawValue) }
        if let oauthClientID { object["oauthClientID"] = .string(oauthClientID) }
        if let megaAccount { object["megaAccount"] = .string(megaAccount) }
        return .object(object)
    }

    private static func warning(_ scope: String, _ key: String, _ detail: String) -> LuskoConfigProblem {
        LuskoConfigProblem(scope: scope + "." + key, severity: .warning, detail: detail)
    }
}
